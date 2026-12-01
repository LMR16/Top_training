"""
Script de Validação Visual e Numérica (Google Colab / PC) para a Ação 1:
  1. Testa o `TennisCourtDetector` (14 Keypoints) usando exatamente o pré-processamento
     oficial em BGR + refinamento de interseção de linhas (`refine_kps`) + homografia
     global dos 14 pontos (`get_trans_matrix`), salvando `court_validation.jpg`.
  2. Testa o `WASB` (3 frames empilhados -> Heatmap) em todo o vídeo,
     calcula a taxa de detecção bruta (%) e salva `wasb_validation.mp4`
     com o rastro da bola e a confiança para inspeção visual.
"""

import os
import sys
import time
import yaml
import argparse
import cv2
import numpy as np
import torch

# Compatibilidade com NumPy 2.0+ exigida pelo TennisCourtDetector/homography.py
if not hasattr(np, "Inf"):
    np.Inf = np.inf


class DotDict(dict):
    """Dicionário que aceita tanto cfg['MODEL'] quanto cfg.MODEL (exigido pelo hrnet.py do WASB-SBDT)."""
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


def load_wasb_hrnet(wasb_repo: str, wasb_weights: str, device: str, width: int = 512, height: int = 288):
    wasb_src = os.path.join(os.path.abspath(wasb_repo), "src")
    if wasb_src not in sys.path:
        sys.path.insert(0, wasb_src)

    from models.hrnet import HRNet

    cfg_path = os.path.join(wasb_src, "configs", "model", "wasb.yaml")
    with open(cfg_path, "r", encoding="utf-8") as f:
        raw_cfg = yaml.safe_load(f)

    raw_cfg["inp_width"] = width
    raw_cfg["inp_height"] = height
    raw_cfg["out_width"] = width
    raw_cfg["out_height"] = height
    cfg = DotDict.from_nested(raw_cfg)

    net = HRNet(cfg).to(device)
    try:
        ckpt = torch.load(wasb_weights, map_location=device, weights_only=False)
    except TypeError:
        ckpt = torch.load(wasb_weights, map_location=device)

    state_dict = ckpt.get("model_state_dict", ckpt.get("state_dict", ckpt))
    clean_sd = {k.replace("module.", "", 1): v for k, v in state_dict.items()}
    net.load_state_dict(clean_sd, strict=False)
    net.eval()
    return net


def extract_subpixel_peak(heatmap: np.ndarray, threshold: float = 0.45):
    """Retorna (norm_x, norm_y, max_conf) usando centro de massa 5x5 ao redor do pico."""
    h, w = heatmap.shape
    max_val = float(np.max(heatmap))
    if max_val < threshold:
        return None
    flat_idx = int(np.argmax(heatmap))
    py, px = divmod(flat_idx, w)

    y1, y2 = max(0, py - 2), min(h, py + 3)
    x1, x2 = max(0, px - 2), min(w, px + 3)
    patch = heatmap[y1:y2, x1:x2]
    total = float(np.sum(patch))
    if total <= 1e-8:
        return (px / float(w), py / float(h), max_val)

    yy, xx = np.mgrid[y1:y2, x1:x2]
    cx = float(np.sum(xx * patch) / total)
    cy = float(np.sum(yy * patch) / total)
    return (cx / float(w), cy / float(h), max_val)


def compute_global_court_homography(points, court_ref):
    """
    Versão compatível com NumPy 2.x / SciPy 1.15+ do `get_trans_matrix` do TennisCourtDetector:
    testa as 12 combinações oficiais de 4 pontos do CourtReference e escolhe a matriz H
    com menor erro médio de reprojeção sobre todos os 14 pontos-chave da quadra.
    """
    refer_kps = np.array(court_ref.key_points, dtype=np.float32).reshape((-1, 1, 2))
    best_matrix = None
    best_dist = float("inf")

    for conf_ind in range(1, 13):
        conf = court_ref.court_conf[conf_ind]
        inds = [court_ref.key_points.index(conf[j]) for j in range(4)]
        inters = [points[idx] for idx in inds]
        if any(p is None or p[0] is None or p[1] is None for p in inters):
            continue

        matrix, _ = cv2.findHomography(np.float32(conf), np.float32(inters), method=0)
        if matrix is None:
            continue
        trans_kps = cv2.perspectiveTransform(refer_kps, matrix).reshape(-1, 2)
        dists = []
        for i in range(12):
            if i not in inds and points[i] is not None and points[i][0] is not None:
                p_obs = np.array([float(points[i][0]), float(points[i][1])], dtype=np.float32)
                dists.append(float(np.linalg.norm(p_obs - trans_kps[i])))
        if dists:
            mean_d = float(np.mean(dists))
            if mean_d < best_dist:
                best_dist = mean_d
                best_matrix = matrix

    return best_matrix, refer_kps


def validate_court_detector(frame_bgr, court_repo, court_weights, out_img_path, device):
    court_abs = os.path.abspath(court_repo)
    if court_abs not in sys.path:
        sys.path.insert(0, court_abs)

    from tracknet import BallTrackerNet
    from postprocess import postprocess, refine_kps
    from court_reference import CourtReference

    net = BallTrackerNet(out_channels=15).to(device)
    try:
        sd = torch.load(court_weights, map_location=device, weights_only=False)
    except TypeError:
        sd = torch.load(court_weights, map_location=device)
    net.load_state_dict(sd)
    net.eval()

    orig_h, orig_w = frame_bgr.shape[:2]
    # IMPORTANTE: TennisCourtDetector foi treinado em BGR nativo do OpenCV (NÃO converter para RGB!)
    frame_720 = cv2.resize(frame_bgr, (1280, 720))
    inp = cv2.resize(frame_bgr, (640, 360)).astype(np.float32) / 255.0
    tensor = torch.from_numpy(np.rollaxis(inp, 2, 0)).unsqueeze(0).to(device)

    t0 = time.perf_counter()
    with torch.no_grad():
        pred = torch.sigmoid(net(tensor)[0]).cpu().numpy()
    dt_ms = (time.perf_counter() - t0) * 1000.0

    # 1. Pós-processamento oficial (HoughCircles + Refinamento de interseção de linhas brancas)
    points_720 = []
    detected_raw = 0
    for k in range(14):
        hm_u8 = (pred[k] * 255).astype(np.uint8)
        x_pred, y_pred = postprocess(hm_u8, scale=2, low_thresh=170, max_radius=25)
        if x_pred is None or y_pred is None:
            peak = extract_subpixel_peak(pred[k], threshold=0.35)
            if peak is not None:
                x_pred, y_pred = peak[0] * 1280.0, peak[1] * 720.0
        if x_pred is not None and y_pred is not None:
            detected_raw += 1
            if k not in [8, 12, 9]:
                try:
                    x_pred, y_pred = refine_kps(frame_720, int(y_pred), int(x_pred))
                except Exception:
                    pass
        points_720.append((x_pred, y_pred))

    # 2. Homografia global segura (NumPy 2.x / SciPy 1.15+) sobre os 14 pontos
    ref = CourtReference()
    matrix_trans, refer_kps = compute_global_court_homography(points_720, ref)
    sx, sy = orig_w / 1280.0, orig_h / 720.0
    vis = frame_bgr.copy()

    if matrix_trans is not None:
        aligned_720 = cv2.perspectiveTransform(refer_kps, matrix_trans).reshape(-1, 2)
        final_pts = [(float(p[0] * sx), float(p[1] * sy)) for p in aligned_720]

        near_half_ref = np.array([
            [ref.left_inner_line[1][0], ref.left_inner_line[1][1]],
            [ref.right_inner_line[1][0], ref.right_inner_line[1][1]],
            [ref.right_inner_line[1][0], ref.net[0][1]],
            [ref.left_inner_line[1][0], ref.net[0][1]],
        ], dtype=np.float32).reshape(-1, 1, 2)

        near_half_720 = cv2.perspectiveTransform(near_half_ref, matrix_trans).reshape(-1, 2)
        near_half_orig = np.array([[int(p[0] * sx), int(p[1] * sy)] for p in near_half_720], dtype=np.int32)
        cv2.polylines(vis, [near_half_orig], isClosed=True, color=(16, 185, 129), thickness=3, lineType=cv2.LINE_AA)

        # Mede erro médio entre keypoints detectados brutos e keypoints alinhados pela homografia global
        errs = []
        for idx_k, raw_p in enumerate(points_720):
            if raw_p[0] is not None and raw_p[1] is not None:
                errs.append(float(np.hypot(raw_p[0] - aligned_720[idx_k][0], raw_p[1] - aligned_720[idx_k][1])))
        mean_err_px = float(np.mean(errs)) if errs else 0.0
        print(f"\n[QUADRA] Keypoints brutos: {detected_raw}/14 | Homografia Global 14-pts OK | Erro médio: {mean_err_px:.2f} px | Tempo: {dt_ms:.1f} ms")
    else:
        final_pts = [(p[0] * sx, p[1] * sy) if p[0] is not None else None for p in points_720]
        print(f"\n[QUADRA] Keypoints brutos: {detected_raw}/14 | Aviso: homografia global não convergiu | Tempo: {dt_ms:.1f} ms")

    for k, pt in enumerate(final_pts):
        if pt is None:
            continue
        px, py = int(pt[0]), int(pt[1])
        cv2.circle(vis, (px, py), 7, (0, 255, 160), -1, cv2.LINE_AA)
        cv2.putText(vis, str(k), (px + 8, py - 4), cv2.FONT_HERSHEY_SIMPLEX, 0.65, (255, 255, 0), 2)

    cv2.imwrite(out_img_path, vis)
    print(f"[QUADRA] Imagem de validação salva em: {out_img_path}")


def validate_wasb(video_path, wasb_repo, wasb_weights, out_video_path, device, width=512, height=288):
    net = load_wasb_hrnet(wasb_repo, wasb_weights, device, width=width, height=height)

    cap = cv2.VideoCapture(video_path)
    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    orig_w = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    orig_h = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    total_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))

    writer = cv2.VideoWriter(out_video_path, cv2.VideoWriter_fourcc(*"mp4v"), fps, (orig_w, orig_h))

    ring = []
    trail = []
    detected_count = 0
    processed = 0
    t_start = time.perf_counter()

    mean = np.array([0.485, 0.456, 0.406], dtype=np.float32).reshape(3, 1, 1)
    std = np.array([0.229, 0.224, 0.225], dtype=np.float32).reshape(3, 1, 1)

    while True:
        ret, frame = cap.read()
        if not ret:
            break
        processed += 1

        resized = cv2.resize(frame, (width, height))
        rgb = cv2.cvtColor(resized, cv2.COLOR_BGR2RGB).astype(np.float32) / 255.0
        norm_chw = (rgb.transpose(2, 0, 1) - mean) / std
        ring.append(norm_chw)
        if len(ring) > 3:
            ring.pop(0)

        vis = frame.copy()
        if len(ring) == 3:
            stacked = np.concatenate(ring, axis=0)
            tensor = torch.from_numpy(stacked).unsqueeze(0).to(device)
            with torch.no_grad():
                out = net(tensor)
                if isinstance(out, dict):
                    out = out[0]
                elif isinstance(out, (list, tuple)):
                    out = out[-1]
                hm = torch.sigmoid(out[0, -1]).cpu().numpy()

            peak = extract_subpixel_peak(hm, threshold=0.45)
            if peak is not None:
                nx, ny, conf = peak
                cx, cy = int(nx * orig_w), int(ny * orig_h)
                detected_count += 1
                trail.append((cx, cy))
                if len(trail) > 15:
                    trail.pop(0)
                cv2.circle(vis, (cx, cy), 8, (16, 185, 129), -1, cv2.LINE_AA)
                cv2.putText(vis, f"WASB {conf:.2f}", (cx + 10, cy - 8),
                            cv2.FONT_HERSHEY_SIMPLEX, 0.55, (16, 185, 129), 2)

        for k in range(1, len(trail)):
            cv2.line(vis, trail[k - 1], trail[k], (0, 230, 180), 2, cv2.LINE_AA)

        writer.write(vis)

    cap.release()
    writer.release()

    elapsed = time.perf_counter() - t_start
    rate = (detected_count / max(1, processed)) * 100.0
    print(f"\n[WASB] Frames processados: {processed}/{total_frames}")
    print(f"[WASB] Detecções brutas:   {detected_count} ({rate:.1f}%)")
    print(f"[WASB] Velocidade média:   {processed / max(0.01, elapsed):.1f} FPS ({device})")
    print(f"[WASB] Vídeo anotado salvo em: {out_video_path}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Validação visual e numérica de WASB + TennisCourtDetector")
    parser.add_argument("--video", required=True)
    parser.add_argument("--wasb-repo", required=True)
    parser.add_argument("--wasb-weights", required=True)
    parser.add_argument("--court-repo", required=True)
    parser.add_argument("--court-weights", required=True)
    parser.add_argument("--out-dir", default="outputs")
    args = parser.parse_args()

    os.makedirs(args.out_dir, exist_ok=True)
    device = "cuda" if torch.cuda.is_available() else "cpu"
    print(f"Executando validação em: {device.upper()}")

    cap = cv2.VideoCapture(args.video)
    cap.set(cv2.CAP_PROP_POS_FRAMES, 10)
    ok, first_frame = cap.read()
    cap.release()
    if not ok:
        raise RuntimeError(f"Não foi possível abrir o vídeo: {args.video}")

    video_stem = os.path.splitext(os.path.basename(args.video))[0]
    validate_court_detector(
        first_frame, args.court_repo, args.court_weights,
        os.path.join(args.out_dir, f"{video_stem}_court.jpg"), device
    )
    validate_wasb(
        args.video, args.wasb_repo, args.wasb_weights,
        os.path.join(args.out_dir, f"{video_stem}_wasb.mp4"), device
    )
