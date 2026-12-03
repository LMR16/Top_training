"""
Exporta o detector automático de 14 pontos-chave da quadra (TennisCourtDetector)
em PyTorch para Apple CoreML (.mlpackage) em FP16.

Entrada esperada pelo App Swift (CourtDetectorCoreML.swift):
  - Nome:  "court_frame"
  - Shape: (1, 3, 360, 640)  [1 frame RGB normalizado 0..1]

Saída esperada pelo App Swift:
  - Nome:  "keypoints_heatmap"
  - Shape: (1, 15, 360, 640) [14 canais para os 14 pontos oficiais da quadra + 1 fundo]
"""

import os
import argparse
import torch
import torch.nn as nn
import coremltools as ct


class CourtDetectorWrapper(nn.Module):
    """Recebe RGB padrão do iOS (0..1) e converte para BGR internamente (formato de treino do TennisCourtDetector)."""
    def __init__(self, base_model: nn.Module):
        super().__init__()
        self.base_model = base_model

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        x_bgr = torch.cat([x[:, 2:3, :, :], x[:, 1:2, :, :], x[:, 0:1, :, :]], dim=1)
        return torch.sigmoid(self.base_model(x_bgr))


def export_court_to_coreml(
    model: nn.Module,
    output_path: str = "../ios_app/Models/CourtKeypoints.mlpackage",
    height: int = 360,
    width: int = 640,
):
    model.eval()
    wrapped = CourtDetectorWrapper(model).eval()
    dummy_input = torch.rand(1, 3, height, width, dtype=torch.float32)

    with torch.no_grad():
        traced = torch.jit.trace(wrapped, dummy_input)

    mlmodel = ct.convert(
        traced,
        convert_to="mlprogram",
        inputs=[ct.TensorType(name="court_frame", shape=dummy_input.shape, dtype=float)],
        outputs=[ct.TensorType(name="keypoints_heatmap")],
        compute_precision=ct.precision.FLOAT16,
        compute_units=ct.ComputeUnit.ALL,
        minimum_deployment_target=ct.target.iOS16,
    )

    mlmodel.author = "Top Training"
    mlmodel.short_description = "Detector automático de 14 pontos-chave da quadra de tênis (FP16 CoreML)."

    os.makedirs(os.path.dirname(os.path.abspath(output_path)), exist_ok=True)
    mlmodel.save(output_path)
    print(f"[OK] Modelo de Quadra CoreML salvo em: {output_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Exporta TennisCourtDetector (14 keypoints) para CoreML")
    parser.add_argument("--weights", required=True, help="Caminho para model_tennis_court_det.pt")
    parser.add_argument("--court-repo", required=True, help="Pasta clonada do repositório TennisCourtDetector")
    parser.add_argument("--out", default="../ios_app/Models/CourtKeypoints.mlpackage")
    args = parser.parse_args()

    import sys
    sys.path.insert(0, os.path.abspath(args.court_repo))
    from tracknet import BallTrackerNet

    net = BallTrackerNet(out_channels=15)
    try:
        sd = torch.load(args.weights, map_location="cpu", weights_only=False)
    except TypeError:
        sd = torch.load(args.weights, map_location="cpu")
    net.load_state_dict(sd)
    export_court_to_coreml(net, output_path=args.out)
