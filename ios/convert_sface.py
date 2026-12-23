#!/usr/bin/env python3
"""Convert OpenCV Zoo SFace ONNX -> int8 CoreML mlpackage.

Build-time only (see fetch-model.sh). Uses coremltools' MIL builder
directly over the ONNX graph (ops: Conv, BatchNormalization, PRelu,
Flatten, Gemm; the Sub/Mul input normalization (x-127.5)/128 is baked
into the CoreML image input scale/bias). No torch needed.

SFace: MobileFaceNet, Apache-2.0, OpenCV Zoo
face_recognition_sface_2021dec.onnx, SHA-256 pinned in fetch-model.sh.
Input: 112x112 BGR image. Output: 128-d embedding (caller L2-normalizes).
"""
import sys

import numpy as np
import onnx
from onnx import numpy_helper

import coremltools as ct
from coremltools.converters.mil import Builder as mb
from coremltools.converters.mil.mil import types


def main(src: str, dst: str) -> None:
    model = onnx.load(src)
    init = {i.name: numpy_helper.to_array(i) for i in model.graph.initializer}
    nodes = [n for n in model.graph.node
             if n.op_type not in ("Sub", "Mul", "Dropout")]
    # Skipped identity-ish nodes: output aliases its input (input
    # normalization is baked into the image input; dropout is identity
    # at inference).
    alias = {n.output[0]: n.input[0] for n in model.graph.node
             if n.op_type in ("Sub", "Mul", "Dropout")}

    @mb.program(
        input_specs=[mb.TensorSpec(shape=(1, 3, 112, 112), dtype=types.fp32)],
        opset_version=ct.target.iOS17,
    )
    def prog(data):
        env = {"data": data}
        for node in nodes:
            def resolve(name):
                while name in alias and name not in env:
                    name = alias[name]
                return env[name] if name in env else init[name]
            ins = [resolve(i) for i in node.input]
            attrs = {a.name: onnx.helper.get_attribute_value(a)
                     for a in node.attribute}
            if node.op_type == "Conv":
                x, w = ins[0], np.asarray(ins[1], dtype=np.float32)
                pads = attrs.get("pads", [0, 0, 0, 0])
                out = mb.conv(
                    x=x, weight=w, strides=attrs.get("strides", [1, 1]),
                    dilations=attrs.get("dilations", [1, 1]),
                    groups=attrs.get("group", 1),
                    pad_type="same" if any(pads) else "valid")
            elif node.op_type == "BatchNormalization":
                x = ins[0]
                gamma, beta, mean, var = (np.asarray(v, dtype=np.float32)
                                          for v in ins[1:5])
                # batch_norm needs 4D; final fc BN is 2D -> reshape.
                shape = x.shape
                if len(shape) == 2:
                    x4 = mb.reshape(x=x, shape=[shape[0], shape[1], 1, 1])
                    y = mb.batch_norm(x=x4, gamma=gamma, beta=beta,
                                      mean=mean, variance=var,
                                      epsilon=float(attrs.get("epsilon", 1e-5)))
                    out = mb.reshape(x=y, shape=shape)
                else:
                    out = mb.batch_norm(x=x, gamma=gamma, beta=beta,
                                        mean=mean, variance=var,
                                        epsilon=float(attrs.get("epsilon", 1e-5)))
            elif node.op_type == "PRelu":
                alpha = np.asarray(ins[1], dtype=np.float32).reshape(-1)
                out = mb.prelu(x=ins[0], alpha=alpha)
            elif node.op_type == "Flatten":
                out = mb.reshape(x=ins[0], shape=[1, 50176])
            elif node.op_type == "Gemm":
                w = np.asarray(ins[1], dtype=np.float32)  # [128, N], transB
                bias = np.asarray(ins[2], dtype=np.float32)
                out = mb.linear(x=ins[0], weight=w, bias=bias)
            else:
                raise ValueError(f"unsupported op {node.op_type}")
            env[node.output[0]] = out
        return env[model.graph.output[0].name]

    mlmodel = ct.convert(
        prog,
        inputs=[ct.ImageType(name="data", shape=(1, 3, 112, 112),
                             scale=1.0 / 128.0,
                             bias=[-127.5 / 128.0] * 3,
                             color_layout=ct.colorlayout.BGR)],
        outputs=[ct.TensorType(name="fc1")],
        minimum_deployment_target=ct.target.iOS17,
        compute_precision=ct.precision.FLOAT16,
    )
    mlmodel.author = "OpenCV Zoo (SFace, Apache-2.0)"
    mlmodel.short_description = "SFace 128-d face embedding (MobileFaceNet)"

    # Int8 weight palettization: ~38 MB fp32 / ~19 MB fp16 -> ~9.8 MB.
    from coremltools.optimize.coreml import (
        OpPalettizerConfig, OptimizationConfig, palettize_weights)
    config = OptimizationConfig(
        global_config=OpPalettizerConfig(mode="kmeans", nbits=8))
    quantized = palettize_weights(mlmodel, config)
    quantized.save(dst)
    print(f"saved {dst}")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
