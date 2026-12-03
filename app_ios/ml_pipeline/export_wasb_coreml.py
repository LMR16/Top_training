"""
Exporta o modelo WASB (3 frames consecutivos -> Heatmap da bola) em PyTorch
para Apple CoreML (.mlpackage) quantizado em FP16, pronto para rodar no
Apple Neural Engine (iPhone SE 2 / A12+ a 30-60 FPS).

Entrada esperada pelo App Swift (BallTrackerCoreML.swift):
  - Nome:  "frames_3xRGB"
  - Shape: (1, 9, 288, 512)  [3 frames RGB consecutivos normalizados em 0..1]
  *(A normalização ImageNet mean/std já fica embutida dentro do grafo CoreML!)*

Saída esperada pelo App Swift:
  - Nome:  "ball_heatmap"
  - Shape: (1, 1, 288, 512)  [Heatmap sigmoide 0..1 do frame atual]
"""

import os
import sys
import yaml
import argparse
import torch
import torch.nn as nn
import coremltools as ct


class DotDict(dict):
    def __getattr__(self, key):
        try:
            return self[key]
        except KeyError:
            raise AttributeError(key)

    __setattr__ = dict.__setitem__
    __delattr__ = dict.__delitem__

    @classmethod
    def from_nested(cls, obj):
        if isinstance(obj, dict):
            return cls({k: cls.from_nested(v) for k, v in obj.items()})
        if isinstance(obj, list):
            return [cls.from_nested(x) for x in obj]
        return obj


class WASBExportWrapper(nn.Module):
    """Embute normalização ImageNet (mean/std) e saída sigmoide limpa (0..1) no último frame."""

    def __init__(self, base_model: nn.Module):
        super().__init__()
        self.base_model = base_model
        mean = torch.tensor([0.485, 0.456, 0.406] * 3, dtype=torch.float32).view(1, 9, 1, 1)
        std = torch.tensor([0.229, 0.224, 0.225] * 3, dtype=torch.float32).view(1, 9, 1, 1)
        self.register_buffer("mean", mean)
        self.register_buffer("std", std)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        x_norm = (x - self.mean) / self.std
        out = self.base_model(x_norm)
        if isinstance(out, dict):
            out = out[0]
        elif isinstance(out, (list, tuple)):
            out = out[-1]
        if out.shape[1] > 1:
            out = out[:, -1:, :, :]
        return torch.sigmoid(out)


def export_wasb_to_coreml(
    model: nn.Module,
    output_path: str = "../ios_app/Models/WASB_BallTracker.mlpackage",
    height: int = 288,
    width: int = 512,
    fp16: bool = True,
):
    model.eval()
    wrapped = WASBExportWrapper(model).eval()

    dummy_input = torch.rand(1, 9, height, width, dtype=torch.float32)
    with torch.no_grad():
        traced = torch.jit.trace(wrapped, dummy_input)

    precision = ct.precision.FLOAT16 if fp16 else ct.precision.FLOAT32

    mlmodel = ct.convert(
        traced,
        convert_to="mlprogram",
        inputs=[ct.TensorType(name="frames_3xRGB", shape=dummy_input.shape, dtype=float)],
        outputs=[ct.TensorType(name="ball_heatmap")],
        compute_precision=precision,
        compute_units=ct.ComputeUnit.ALL,
        minimum_deployment_target=ct.target.iOS16,
    )

    mlmodel.author = "Top Training"
    mlmodel.short_description = (
        f"WASB Tennis Ball Tracker (3 frames {width}x{height}) otimizado em FP16 para Apple Neural Engine."
    )

    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    mlmodel.save(output_path)
    print(f"[OK] Modelo CoreML salvo com sucesso em: {output_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Exporta WASB PyTorch para CoreML (.mlpackage)")
    parser.add_argument("--weights", required=True, help="Caminho para wasb_tennis_best.pth.tar")
    parser.add_argument("--wasb-repo", required=True, help="Pasta clonada do repositório oficial WASB-SBDT")
    parser.add_argument("--out", default="../ios_app/Models/WASB_BallTracker.mlpackage")
    parser.add_argument("--height", type=int, default=288)
    parser.add_argument("--width", type=int, default=512)
    args = parser.parse_args()

    wasb_src = os.path.join(os.path.abspath(args.wasb_repo), "src")
    sys.path.insert(0, wasb_src)
    from models.hrnet import HRNet

    cfg_path = os.path.join(wasb_src, "configs", "model", "wasb.yaml")
    with open(cfg_path, "r", encoding="utf-8") as f:
        raw_cfg = yaml.safe_load(f)
    raw_cfg["inp_width"] = args.width
    raw_cfg["inp_height"] = args.height
    raw_cfg["out_width"] = args.width
    raw_cfg["out_height"] = args.height

    net = HRNet(DotDict.from_nested(raw_cfg))
    try:
        ckpt = torch.load(args.weights, map_location="cpu", weights_only=False)
    except TypeError:
        ckpt = torch.load(args.weights, map_location="cpu")

    state_dict = ckpt.get("model_state_dict", ckpt.get("state_dict", ckpt))
    clean_sd = {k.replace("module.", "", 1): v for k, v in state_dict.items()}
    net.load_state_dict(clean_sd, strict=False)

    export_wasb_to_coreml(net, output_path=args.out, height=args.height, width=args.width, fp16=True)
