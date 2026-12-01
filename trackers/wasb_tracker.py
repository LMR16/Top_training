import os
import cv2
import numpy as np
import torch
from trackers._hrnet_wasb import HRNet


class _DotDict(dict):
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


_WASB_CFG = {
    "name": "hrnet",
    "frames_in": 3,
    "frames_out": 3,
    "inp_height": 288,
    "inp_width": 512,
    "out_height": 288,
    "out_width": 512,
    "rgb_diff": False,
    "out_scales": [0],
    "MODEL": {
        "EXTRA": {
            "FINAL_CONV_KERNEL": 1,
            "PRETRAINED_LAYERS": ["*"],
            "STEM": {"INPLANES": 64, "STRIDES": [1, 1]},
            "STAGE1": {
                "NUM_MODULES": 1, "NUM_BRANCHES": 1, "BLOCK": "BOTTLENECK",
                "NUM_BLOCKS": [1], "NUM_CHANNELS": [32], "FUSE_METHOD": "SUM"
            },
            "STAGE2": {
                "NUM_MODULES": 1, "NUM_BRANCHES": 2, "BLOCK": "BASIC",
                "NUM_BLOCKS": [2, 2], "NUM_CHANNELS": [16, 32], "FUSE_METHOD": "SUM"
            },
            "STAGE3": {
                "NUM_MODULES": 1, "NUM_BRANCHES": 3, "BLOCK": "BASIC",
                "NUM_BLOCKS": [2, 2, 2], "NUM_CHANNELS": [16, 32, 64], "FUSE_METHOD": "SUM"
            },
            "STAGE4": {
                "NUM_MODULES": 1, "NUM_BRANCHES": 4, "BLOCK": "BASIC",
                "NUM_BLOCKS": [2, 2, 2, 2], "NUM_CHANNELS": [16, 32, 64, 128], "FUSE_METHOD": "SUM"
            },
            "DECONV": {"NUM_DECONVS": 0, "KERNEL_SIZE": [], "NUM_BASIC_BLOCKS": 2}
        },
        "INIT_WEIGHTS": False
    }
}


class WASBTracker:
    """
    Rastreador Temporal Multi-Frame WASB (3 frames empilhados -> Heatmap subpixel).
    Retorna caixas padronizadas `{1: [x1, y1, x2, y2]}` 100% compatíveis com
    `BallTracker.interpolate_ball_positions()` e `BallTracker.detect_bounces()`.
    """

    def __init__(self, weights_path: str, width: int = 512, height: int = 288, conf_threshold: float = 0.45):
        self.weights_path = weights_path
        self.width = width
        self.height = height
        self.conf_threshold = conf_threshold
        self.device = "cuda" if torch.cuda.is_available() else "cpu"
        self.mean = np.array([0.485, 0.456, 0.406], dtype=np.float32).reshape(3, 1, 1)
        self.std = np.array([0.229, 0.224, 0.225], dtype=np.float32).reshape(3, 1, 1)
        self.ring = []

        if not os.path.exists(weights_path):
            raise FileNotFoundError(f"Peso WASB não encontrado em: {weights_path}")

        cfg = _DotDict.from_nested(_WASB_CFG)
        self.model = HRNet(cfg).to(self.device)
        try:
            ckpt = torch.load(weights_path, map_location=self.device, weights_only=False)
        except TypeError:
            ckpt = torch.load(weights_path, map_location=self.device)

        sd = ckpt.get("model_state_dict", ckpt.get("state_dict", ckpt))
        clean_sd = {k.replace("module.", "", 1): v for k, v in sd.items()}
        self.model.load_state_dict(clean_sd, strict=False)
        self.model.eval()

    def reset(self):
        self.ring = []

    def detect_frame(self, frame_bgr: np.ndarray) -> dict:
        orig_h, orig_w = frame_bgr.shape[:2]
        resized = cv2.resize(frame_bgr, (self.width, self.height))
        rgb = cv2.cvtColor(resized, cv2.COLOR_BGR2RGB).astype(np.float32) / 255.0
        norm_chw = (rgb.transpose(2, 0, 1) - self.mean) / self.std

        self.ring.append(norm_chw)
        if len(self.ring) > 3:
            self.ring.pop(0)
        if len(self.ring) < 3:
            return {}

        stacked = np.concatenate(self.ring, axis=0)
        tensor = torch.from_numpy(stacked).unsqueeze(0).to(self.device)

        with torch.no_grad():
            out = self.model(tensor)
            if isinstance(out, dict):
                out = out[0]
            elif isinstance(out, (list, tuple)):
                out = out[-1]
            hm = torch.sigmoid(out[0, -1]).cpu().numpy()

        max_v = float(np.max(hm))
        if max_v < self.conf_threshold:
            return {}

        h, w = hm.shape
        py, px = divmod(int(np.argmax(hm)), w)
        y1, y2 = max(0, py - 2), min(h, py + 3)
        x1, x2 = max(0, px - 2), min(w, px + 3)
        patch = hm[y1:y2, x1:x2]
        s = float(np.sum(patch))
        if s > 1e-8:
            yy, xx = np.mgrid[y1:y2, x1:x2]
            cx = float(np.sum(xx * patch) / s) / float(w) * orig_w
            cy = float(np.sum(yy * patch) / s) / float(h) * orig_h
        else:
            cx = (px / float(w)) * orig_w
            cy = (py / float(h)) * orig_h

        # Constrói caixa padronizada 14x14 px centrada no centroide subpixel
        r = 7.0
        return {1: [cx - r, cy - r, cx + r, cy + r]}
