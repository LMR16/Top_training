import os
import cv2
import numpy as np
import torch
import torch.nn as nn


class _ConvBlock(nn.Module):
    def __init__(self, in_channels, out_channels, kernel_size=3, pad=1, stride=1, bias=True):
        super().__init__()
        self.block = nn.Sequential(
            nn.Conv2d(in_channels, out_channels, kernel_size, stride=stride, padding=pad, bias=bias),
            nn.ReLU(),
            nn.BatchNorm2d(out_channels)
        )

    def forward(self, x):
        return self.block(x)


class _BallTrackerNet(nn.Module):
    """Arquitetura U-Net/TrackNet do TennisCourtDetector (14 keypoints + 1 fundo)."""
    def __init__(self, out_channels=15):
        super().__init__()
        self.out_channels = out_channels
        self.conv1 = _ConvBlock(3, 64)
        self.conv2 = _ConvBlock(64, 64)
        self.pool1 = nn.MaxPool2d(2, 2)
        self.conv3 = _ConvBlock(64, 128)
        self.conv4 = _ConvBlock(128, 128)
        self.pool2 = nn.MaxPool2d(2, 2)
        self.conv5 = _ConvBlock(128, 256)
        self.conv6 = _ConvBlock(256, 256)
        self.conv7 = _ConvBlock(256, 256)
        self.pool3 = nn.MaxPool2d(2, 2)
        self.conv8 = _ConvBlock(256, 512)
        self.conv9 = _ConvBlock(512, 512)
        self.conv10 = _ConvBlock(512, 512)
        self.ups1 = nn.Upsample(scale_factor=2)
        self.conv11 = _ConvBlock(512, 256)
        self.conv12 = _ConvBlock(256, 256)
        self.conv13 = _ConvBlock(256, 256)
        self.ups2 = nn.Upsample(scale_factor=2)
        self.conv14 = _ConvBlock(256, 128)
        self.conv15 = _ConvBlock(128, 128)
        self.ups3 = nn.Upsample(scale_factor=2)
        self.conv16 = _ConvBlock(128, 64)
        self.conv17 = _ConvBlock(64, 64)
        self.conv18 = _ConvBlock(64, self.out_channels)

    def forward(self, x):
        x = self.pool1(self.conv2(self.conv1(x)))
        x = self.pool2(self.conv4(self.conv3(x)))
        x = self.pool3(self.conv7(self.conv6(self.conv5(x))))
        x = self.ups1(self.conv10(self.conv9(self.conv8(x))))
        x = self.ups2(self.conv13(self.conv12(self.conv11(x))))
        x = self.ups3(self.conv15(self.conv14(x)))
        return self.conv18(self.conv17(self.conv16(x)))


class _CourtReference:
    """Coordenadas de referência oficiais dos 14 pontos-chave da quadra."""
    def __init__(self):
        self.baseline_top = ((286, 561), (1379, 561))
        self.baseline_bottom = ((286, 2935), (1379, 2935))
        self.net = ((286, 1748), (1379, 1748))
        self.left_court_line = ((286, 561), (286, 2935))
        self.right_court_line = ((1379, 561), (1379, 2935))
        self.left_inner_line = ((423, 561), (423, 2935))
        self.right_inner_line = ((1242, 561), (1242, 2935))
        self.middle_line = ((832, 1110), (832, 2386))
        self.top_inner_line = ((423, 1110), (1242, 1110))
        self.bottom_inner_line = ((423, 2386), (1242, 2386))

        self.key_points = [
            *self.baseline_top, *self.baseline_bottom,
            *self.left_inner_line, *self.right_inner_line,
            *self.top_inner_line, *self.bottom_inner_line,
            *self.middle_line
        ]

        self.court_conf = {
            1: [*self.baseline_top, *self.baseline_bottom],
            2: [self.left_inner_line[0], self.right_inner_line[0], self.left_inner_line[1], self.right_inner_line[1]],
            3: [self.left_inner_line[0], self.right_court_line[0], self.left_inner_line[1], self.right_court_line[1]],
            4: [self.left_court_line[0], self.right_inner_line[0], self.left_court_line[1], self.right_inner_line[1]],
            5: [*self.top_inner_line, *self.bottom_inner_line],
            6: [*self.top_inner_line, self.left_inner_line[1], self.right_inner_line[1]],
            7: [self.left_inner_line[0], self.right_inner_line[0], *self.bottom_inner_line],
            8: [self.right_inner_line[0], self.right_court_line[0], self.right_inner_line[1], self.right_court_line[1]],
            9: [self.left_court_line[0], self.left_inner_line[0], self.left_court_line[1], self.left_inner_line[1]],
            10: [self.top_inner_line[0], self.middle_line[0], self.bottom_inner_line[0], self.middle_line[1]],
            11: [self.middle_line[0], self.top_inner_line[1], self.middle_line[1], self.bottom_inner_line[1]],
            12: [*self.bottom_inner_line, self.left_inner_line[1], self.right_inner_line[1]],
        }


def _extract_subpixel_peak(hm: np.ndarray, threshold: float = 0.35):
    h, w = hm.shape
    max_v = float(np.max(hm))
    if max_v < threshold:
        return None
    py, px = divmod(int(np.argmax(hm)), w)
    y1, y2 = max(0, py - 2), min(h, py + 3)
    x1, x2 = max(0, px - 2), min(w, px + 3)
    patch = hm[y1:y2, x1:x2]
    s = float(np.sum(patch))
    if s <= 1e-8:
        return (px / float(w), py / float(h))
    yy, xx = np.mgrid[y1:y2, x1:x2]
    return (float(np.sum(xx * patch) / s) / float(w), float(np.sum(yy * patch) / s) / float(h))


def _line_intersection(l1, l2):
    x1, y1, x2, y2 = [float(v) for v in l1]
    x3, y3, x4, y4 = [float(v) for v in l2]
    denom = (x1 - x2) * (y3 - y4) - (y1 - y2) * (x3 - x4)
    if abs(denom) < 1e-6:
        return None
    px = ((x1 * y2 - y1 * x2) * (x3 - x4) - (x1 - x2) * (x3 * y4 - y3 * x4)) / denom
    py = ((x1 * y2 - y1 * x2) * (y3 - y4) - (y1 - y2) * (x3 * y4 - y3 * x4)) / denom
    return (px, py)


def _refine_keypoint(img_720: np.ndarray, x_ct: int, y_ct: int, crop_size: int = 40):
    """Refina um ponto-chave encontrando a interseção real das 2 linhas brancas pintadas na quadra."""
    h, w = img_720.shape[:2]
    x_min, x_max = max(0, x_ct - crop_size), min(w, x_ct + crop_size)
    y_min, y_max = max(0, y_ct - crop_size), min(h, y_ct + crop_size)
    crop = img_720[y_min:y_max, x_min:x_max]
    if crop.size == 0:
        return (float(x_ct), float(y_ct))

    gray = cv2.cvtColor(crop, cv2.COLOR_BGR2GRAY)
    bw = cv2.threshold(gray, 155, 255, cv2.THRESH_BINARY)[1]
    raw_lines = cv2.HoughLinesP(bw, 1, np.pi / 180, 30, minLineLength=10, maxLineGap=30)
    if raw_lines is None:
        return (float(x_ct), float(y_ct))

    lines = raw_lines.reshape(-1, 4)
    if len(lines) < 2:
        return (float(x_ct), float(y_ct))
    # Separa em 2 grupos de ângulo mais distintos (vertical vs horizontal da quadra)
    angles = [np.degrees(np.arctan2(l[3] - l[1], l[2] - l[0])) % 180.0 for l in lines]
    best_pair = None
    best_diff = 0.0
    for i in range(len(lines)):
        for j in range(i + 1, len(lines)):
            diff = min(abs(angles[i] - angles[j]), 180.0 - abs(angles[i] - angles[j]))
            if diff > best_diff:
                best_diff = diff
                best_pair = (lines[i], lines[j])

    if best_pair is not None and best_diff >= 25.0:
        inter = _line_intersection(best_pair[0], best_pair[1])
        if inter is not None:
            ix, iy = inter
            if 0 <= ix < crop.shape[1] and 0 <= iy < crop.shape[0]:
                return (float(x_min + ix), float(y_min + iy))
    return (float(x_ct), float(y_ct))


class AutoCourtDetector:
    """Detector automático de quadra (14 keypoints + refinamento + homografia global)."""

    def __init__(self, weights_path: str):
        self.weights_path = weights_path
        self.device = "cuda" if torch.cuda.is_available() else "cpu"
        self.model = None
        self.ref = _CourtReference()

    def is_available(self) -> bool:
        return os.path.exists(self.weights_path)

    def _ensure_loaded(self):
        if self.model is not None:
            return
        if not self.is_available():
            raise FileNotFoundError(f"Peso do detector de quadra não encontrado em: {self.weights_path}")
        net = _BallTrackerNet(out_channels=15).to(self.device)
        try:
            sd = torch.load(self.weights_path, map_location=self.device, weights_only=False)
        except TypeError:
            sd = torch.load(self.weights_path, map_location=self.device)
        net.load_state_dict(sd)
        net.eval()
        self.model = net

    def detect_half_court(self, frame_bgr: np.ndarray, side: str = "near") -> dict:
        """
        Detecta os 14 keypoints e retorna os 4 cantos oficiais da meia-quadra de simples:
          [Fundo Esquerdo, Fundo Direito, Rede Direita, Rede Esquerda] na resolução original do frame.
        """
        self._ensure_loaded()
        orig_h, orig_w = frame_bgr.shape[:2]

        # BGR nativo (como treinado no TennisCourtDetector)
        frame_720 = cv2.resize(frame_bgr, (1280, 720))
        inp = cv2.resize(frame_bgr, (640, 360)).astype(np.float32) / 255.0
        tensor = torch.from_numpy(np.rollaxis(inp, 2, 0)).unsqueeze(0).to(self.device)

        with torch.no_grad():
            pred = torch.sigmoid(self.model(tensor)[0]).cpu().numpy()

        points_720 = []
        detected_raw = 0
        for k in range(14):
            hm_u8 = (pred[k] * 255).astype(np.uint8)
            _, bw = cv2.threshold(hm_u8, 170, 255, cv2.THRESH_BINARY)
            circles = cv2.HoughCircles(bw, cv2.HOUGH_GRADIENT, dp=1, minDist=20, param1=50, param2=2, minRadius=10, maxRadius=25)
            x_pred, y_pred = None, None
            if circles is not None:
                x_pred = float(circles[0][0][0] * 2.0)
                y_pred = float(circles[0][0][1] * 2.0)
            else:
                pk = _extract_subpixel_peak(pred[k], threshold=0.35)
                if pk is not None:
                    x_pred, y_pred = pk[0] * 1280.0, pk[1] * 720.0

            if x_pred is not None and y_pred is not None:
                detected_raw += 1
                if k not in [8, 12, 9]:
                    x_pred, y_pred = _refine_keypoint(frame_720, int(x_pred), int(y_pred))
            points_720.append((x_pred, y_pred))

        # Homografia global sobre as 12 combinações oficiais
        refer_kps = np.array(self.ref.key_points, dtype=np.float32).reshape((-1, 1, 2))
        best_matrix = None
        best_dist = float("inf")

        for conf_ind in range(1, 13):
            conf = self.ref.court_conf[conf_ind]
            inds = [self.ref.key_points.index(conf[j]) for j in range(4)]
            inters = [points_720[idx] for idx in inds]
            if any(p is None or p[0] is None or p[1] is None for p in inters):
                continue
            mat, _ = cv2.findHomography(np.float32(conf), np.float32(inters), method=0)
            if mat is None:
                continue
            trans = cv2.perspectiveTransform(refer_kps, mat).reshape(-1, 2)
            dists = []
            for i in range(12):
                if i not in inds and points_720[i][0] is not None:
                    dists.append(float(np.linalg.norm(np.array(points_720[i], dtype=np.float32) - trans[i])))
            if dists:
                md = float(np.mean(dists))
                if md < best_dist:
                    best_dist = md
                    best_matrix = mat

        if best_matrix is None:
            return {"ok": False, "detected_keypoints": detected_raw, "pixel_points": []}

        sx, sy = orig_w / 1280.0, orig_h / 720.0
        if side == "far":
            half_ref = np.array([
                [self.ref.left_inner_line[0][0], self.ref.left_inner_line[0][1]],
                [self.ref.right_inner_line[0][0], self.ref.right_inner_line[0][1]],
                [self.ref.right_inner_line[0][0], self.ref.net[0][1]],
                [self.ref.left_inner_line[0][0], self.ref.net[0][1]],
            ], dtype=np.float32).reshape(-1, 1, 2)
        else:
            half_ref = np.array([
                [self.ref.left_inner_line[1][0], self.ref.left_inner_line[1][1]],
                [self.ref.right_inner_line[1][0], self.ref.right_inner_line[1][1]],
                [self.ref.right_inner_line[1][0], self.ref.net[0][1]],
                [self.ref.left_inner_line[1][0], self.ref.net[0][1]],
            ], dtype=np.float32).reshape(-1, 1, 2)

        half_720 = cv2.perspectiveTransform(half_ref, best_matrix).reshape(-1, 2)
        pixel_points = [[round(float(p[0] * sx), 1), round(float(p[1] * sy), 1)] for p in half_720]

        return {
            "ok": True,
            "detected_keypoints": detected_raw,
            "mean_error_px": round(best_dist, 2),
            "pixel_points": pixel_points
        }
