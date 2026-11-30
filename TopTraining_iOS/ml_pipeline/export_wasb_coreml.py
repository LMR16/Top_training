"""
Exporta o modelo WASB (3 frames consecutivos -> Heatmap da bola) em PyTorch
para Apple CoreML (.mlpackage) quantizado em FP16, pronto para rodar no
Apple Neural Engine (iPhone SE 2 / A12+ a 30-60 FPS).

Entrada esperada pelo App Swift (BallTrackerCoreML.swift):
  - Nome:  "frames_3xRGB"
  - Shape: (1, 9, 288, 512)  [3 frames RGB consecutivos normalizados em 0..1]

Saída esperada pelo App Swift:
  - Nome:  "ball_heatmap"
  - Shape: (1, 1, 288, 512)  [ou (1, 3, 288, 512) -> app lê o último canal]
"""

import os
import argparse
import torch
import torch.nn as nn
import coremltools as ct


class WASBExportWrapper(nn.Module):
    """Encapsula o modelo WASB garantindo saída sigmoide limpa (0..1) no último frame."""

    def __init__(self, base_model: nn.Module):
        super().__init__()
        self.base_model = base_model

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        out = self.base_model(x)
        # Alguns repositórios WASB retornam dict {0: tensor} ou lista de escalas
        if isinstance(out, dict):
            out = out[0]
        elif isinstance(out, (list, tuple)):
            out = out[-1]
        # Mantém apenas o heatmap do frame atual (último canal) em [0, 1]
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
        inputs=[
            ct.TensorType(
                name="frames_3xRGB",
                shape=dummy_input.shape,
                dtype=float,
            )
        ],
        outputs=[ct.TensorType(name="ball_heatmap")],
        compute_precision=precision,
        compute_units=ct.ComputeUnit.ALL,  # CPU + GPU + Apple Neural Engine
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
    parser.add_argument("--weights", required=True, help="Caminho para o checkpoint .pth.tar / .pt do WASB")
    parser.add_argument("--wasb-repo", required=True, help="Pasta clonada do repositório oficial wasb-sbd")
    parser.add_argument("--out", default="../ios_app/Models/WASB_BallTracker.mlpackage")
    parser.add_argument("--height", type=int, default=288)
    parser.add_argument("--width", type=int, default=512)
    args = parser.parse_args()

    import sys
    sys.path.insert(0, os.path.abspath(args.wasb_repo))

    # Carrega a arquitetura HRNet do repositório oficial wasb-sbd
    from models.hrnet import HRNet

    cfg = {
        "frames_in": 3,
        "frames_out": 3,
        "inp_height": args.height,
        "inp_width": args.width,
        "out_scales": [0],
    }
    net = HRNet(cfg)
    ckpt = torch.load(args.weights, map_location="cpu")
    state_dict = ckpt.get("model_state_dict", ckpt.get("state_dict", ckpt))
    net.load_state_dict(state_dict, strict=False)

    export_wasb_to_coreml(net, output_path=args.out, height=args.height, width=args.width, fp16=True)
