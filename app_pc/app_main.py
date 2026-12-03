import os
import sys
import time
import base64
import pickle
import threading
import webbrowser
import cv2
import numpy as np
from fastapi import FastAPI, HTTPException, Request
from fastapi.staticfiles import StaticFiles
from fastapi.responses import FileResponse, StreamingResponse
from pydantic import BaseModel
import uvicorn

# Garante que a raiz do projeto está no sys.path
APP_PC_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT_DIR = os.path.abspath(os.path.join(APP_PC_DIR, ".."))
if ROOT_DIR not in sys.path:
    sys.path.insert(0, ROOT_DIR)

from app_pc.trackers.ball_tracker import BallTracker
from app_pc.trackers.wasb_tracker import WASBTracker
from app_pc.core.homography import HomographyManager
from app_pc.core.court_detector import AutoCourtDetector
from app_pc.core.game_engine import GameEngine
from app_pc.core.storage import StorageManager

VIDEOS_DIR = os.path.join(APP_PC_DIR, "videos")
STUBS_DIR = os.path.join(APP_PC_DIR, "stubs")
MODELS_DIR = os.path.join(ROOT_DIR, "models")

app = FastAPI(title="Top Training — Tennis Analytics")


@app.middleware("http")
async def disable_static_cache(request: Request, call_next):
    response = await call_next(request)
    if request.url.path == "/" or request.url.path.startswith("/static"):
        response.headers["Cache-Control"] = "no-store, no-cache, must-revalidate, max-age=0"
        response.headers["Pragma"] = "no-cache"
        response.headers["Expires"] = "0"
    return response


STATIC_DIR = os.path.join(os.path.dirname(__file__), "static")
os.makedirs(STATIC_DIR, exist_ok=True)
app.mount("/static", StaticFiles(directory=STATIC_DIR), name="static")

storage = StorageManager(data_dir=os.path.join(os.path.dirname(__file__), "data"))
homography = HomographyManager(width_m=8.23, length_m=11.885)
saved_h = storage.load_homography()
if saved_h:
    homography.load_from_dict(saved_h)

game_engine = GameEngine(homography)

MODEL_PATH = os.path.join(MODELS_DIR, "yolov8_best_2.pt")
WASB_MODEL_PATH = os.path.join(MODELS_DIR, "wasb_tennis_best.pth.tar")
COURT_MODEL_PATH = os.path.join(MODELS_DIR, "model_tennis_court_det.pt")

_tracker_instance = None
_wasb_instance = None
_court_detector_instance = None
_tracker_lock = threading.Lock()


def get_tracker() -> BallTracker:
    global _tracker_instance
    with _tracker_lock:
        if _tracker_instance is None:
            _tracker_instance = BallTracker(MODEL_PATH)
        return _tracker_instance


def get_wasb_tracker() -> WASBTracker:
    global _wasb_instance
    with _tracker_lock:
        if _wasb_instance is None:
            _wasb_instance = WASBTracker(WASB_MODEL_PATH)
        return _wasb_instance


def get_court_detector() -> AutoCourtDetector:
    global _court_detector_instance
    with _tracker_lock:
        if _court_detector_instance is None:
            _court_detector_instance = AutoCourtDetector(COURT_MODEL_PATH)
        return _court_detector_instance


def _open_camera_low_latency(cam_idx: int) -> cv2.VideoCapture:
    """Abre a câmera com DirectShow no Windows e buffer de 1 quadro para eliminar atraso acumulado."""
    if os.name == "nt":
        cap = cv2.VideoCapture(cam_idx, cv2.CAP_DSHOW)
        if not cap.isOpened():
            cap = cv2.VideoCapture(cam_idx)
    else:
        cap = cv2.VideoCapture(cam_idx)

    if cap.isOpened():
        cap.set(cv2.CAP_PROP_BUFFERSIZE, 1)
        cap.set(cv2.CAP_PROP_FOURCC, cv2.VideoWriter_fourcc(*"MJPG"))
        cap.set(cv2.CAP_PROP_FRAME_WIDTH, 1280)
        cap.set(cv2.CAP_PROP_FRAME_HEIGHT, 720)
        cap.set(cv2.CAP_PROP_FPS, 30)
    return cap


def list_input_videos() -> list:
    vid_dir = VIDEOS_DIR
    if not os.path.exists(vid_dir):
        return []
    exts = (".mp4", ".mov", ".avi", ".mkv")
    files = [f for f in sorted(os.listdir(vid_dir)) if f.lower().endswith(exts)]

    # Prioriza vídeos que já possuem cache de detecção em app_pc/stubs/
    model_stem = os.path.splitext(os.path.basename(MODEL_PATH))[0]
    stubs_dir = STUBS_DIR

    def sort_key(fname: str):
        stem = os.path.splitext(fname)[0]
        stub_file = os.path.join(stubs_dir, f"{stem}_{model_stem}_detections.pkl")
        has_stub = os.path.exists(stub_file)
        return (0 if has_stub else 1, fname.lower())

    return sorted(files, key=sort_key)


class TrainingState:
    def __init__(self):
        self.lock = threading.Lock()
        self.reset()

    def reset(self):
        self.active = False
        self.analyzing = False
        self.analysis_done = False
        self.finished = False
        self.status_msg = "Pronto"
        self.player = "Jogador"
        self.level = "basico"
        self.target_zone = 0
        self.source_type = "video"
        self.source_id = ""
        self.current_frame_idx = 0
        self.total_frames = 0
        self.fps = 30.0
        self.score = 0
        self.hits = 0
        self.misses = 0
        self.accuracy = 0.0
        self.events = []
        self.zone_stats = []
        self.most_hits_summary = ""
        self.most_misses_summary = ""
        self.latest_jpeg = None
        self.stop_requested = False
        self.video_paused = False
        self.seek_frame = -1
        self.filter_ball_only = True
        self.active_segments = []
        self.active_total_sec = 0.0
        self.last_video_path = ""
        self.last_model_type = "wasb"
        self.last_detections = []


training_state = TrainingState()


class CalibrateRequest(BaseModel):
    pixel_points: list
    width_m: float = 8.23
    length_m: float = 11.885
    source_type: str = "video"
    source_id: str = ""


class ValidatePointRequest(BaseModel):
    u: float
    v: float
    level: str = "basico"


class StartTrainingRequest(BaseModel):
    player: str
    level: str
    target_zone: int
    source_type: str       # "video" ou "camera"
    source_id: str         # nome do arquivo ou índice "0", "1", "2"
    model_type: str = "wasb"  # "wasb" (verde) ou "yolo" (azul)


class AutoCalibrateRequest(BaseModel):
    source_type: str = "video"
    source_id: str = ""
    side: str = "near"     # "near" (meia-quadra próxima) ou "far" (meia-quadra oposta)


class VideoControlRequest(BaseModel):
    action: str       # "toggle_pause", "restart", "seek", "toggle_ball_only"
    frame: int = 0


class ExportHighlightsRequest(BaseModel):
    with_overlay: bool = True


class ProfileRequest(BaseModel):
    name: str


def _build_profiles_meta() -> dict:
    profiles = storage.load_profiles()
    meta = {}
    for pname, pdata in profiles.items():
        sessions = pdata.get("sessions", [])
        best_score = max((s.get("score", 0) for s in sessions), default=0)
        meta[pname] = {
            "name": pname,
            "sessions_count": len(sessions),
            "best_score": best_score
        }
    return meta


@app.get("/")
def index():
    return FileResponse(os.path.join(STATIC_DIR, "index.html"))


@app.get("/api/init")
def api_init():
    profiles = storage.load_profiles()
    return {
        "profiles": list(profiles.keys()),
        "profiles_meta": _build_profiles_meta(),
        "videos": list_input_videos(),
        "cameras": [
            {"id": "0", "label": "Câmera 0 (USB / Padrão)"},
            {"id": "1", "label": "Câmera 1 (Secundária)"},
            {"id": "2", "label": "Câmera 2 (Externa)"}
        ],
        "homography": homography.to_dict(),
        "models_available": {
            "wasb": os.path.exists(WASB_MODEL_PATH),
            "yolo": os.path.exists(MODEL_PATH),
            "court_auto": os.path.exists(COURT_MODEL_PATH)
        },
        "zones": {
            "basico": game_engine.get_zones("basico"),
            "medio": game_engine.get_zones("medio"),
            "avancado": game_engine.get_zones("avancado")
        },
        "ranking": storage.get_ranking()
    }


@app.post("/api/profile")
def api_create_or_select_profile(req: ProfileRequest):
    clean = req.name.strip() or "Jogador"
    storage.get_or_create_profile(clean)
    return {
        "player": clean,
        "profiles": list(storage.load_profiles().keys()),
        "profiles_meta": _build_profiles_meta()
    }


@app.get("/api/frame_snapshot")
def api_frame_snapshot(source_type: str = "video", source_id: str = ""):
    if source_type == "camera":
        cam_idx = int(source_id) if str(source_id).isdigit() else 0
        actual_id = str(cam_idx)
        cap = _open_camera_low_latency(cam_idx)
    else:
        videos = list_input_videos()
        vid_name = source_id if source_id in videos else (videos[0] if videos else "")
        if not vid_name:
            raise HTTPException(status_code=404, detail="Nenhum vídeo encontrado em app_pc/videos.")
        actual_id = vid_name
        vid_path = os.path.join(VIDEOS_DIR, vid_name)
        cap = cv2.VideoCapture(vid_path)
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
        if total > 15:
            cap.set(cv2.CAP_PROP_POS_FRAMES, 10)

    ret, frame = cap.read()
    cap.release()
    if not ret or frame is None:
        raise HTTPException(status_code=400, detail=f"Não foi possível capturar imagem da fonte ({source_type}:{source_id}).")

    h, w = frame.shape[:2]
    src_key = f"{source_type}:{actual_id}"
    saved_cal = storage.load_homography()
    if saved_cal:
        homography.load_from_dict(saved_cal, source_key=src_key)

    ok, buf = cv2.imencode(".jpg", frame, [int(cv2.IMWRITE_JPEG_QUALITY), 88])
    if not ok:
        raise HTTPException(status_code=500, detail="Erro ao codificar frame JPEG.")

    b64 = base64.b64encode(buf.tobytes()).decode("ascii")
    return {
        "width": w,
        "height": h,
        "source_type": source_type,
        "source_id": actual_id,
        "image_base64": f"data:image/jpeg;base64,{b64}",
        "homography": homography.to_dict()
    }


@app.post("/api/calibrate")
def api_calibrate(req: CalibrateRequest):
    if len(req.pixel_points) != 4:
        raise HTTPException(status_code=400, detail="Forneça exatamente 4 pontos.")
    src_key = f"{req.source_type}:{req.source_id}" if req.source_id else ""
    cal = homography.calibrate(
        req.pixel_points,
        width_m=req.width_m,
        length_m=req.length_m,
        source_key=src_key
    )
    storage.save_homography(cal)
    return {
        "homography": cal,
        "zones": {
            "basico": game_engine.get_zones("basico"),
            "medio": game_engine.get_zones("medio"),
            "avancado": game_engine.get_zones("avancado")
        }
    }


@app.post("/api/videos/upload")
async def api_upload_video(request: Request, filename: str = "video_importado.mp4"):
    """Importa qualquer vídeo selecionado pelo usuário no PC direto para app_pc/videos/."""
    base = os.path.basename(filename).strip()
    if not base:
        raise HTTPException(status_code=400, detail="Nome de arquivo inválido.")
    ext = os.path.splitext(base)[1].lower()
    if ext not in (".mp4", ".mov", ".avi", ".mkv"):
        raise HTTPException(status_code=400, detail="Formato não suportado. Use .mp4, .mov, .avi ou .mkv.")

    vid_dir = VIDEOS_DIR
    os.makedirs(vid_dir, exist_ok=True)
    dest_path = os.path.join(vid_dir, base)

    total_bytes = 0
    with open(dest_path, "wb") as out_f:
        async for chunk in request.stream():
            if chunk:
                out_f.write(chunk)
                total_bytes += len(chunk)

    if total_bytes == 0:
        try:
            os.remove(dest_path)
        except OSError:
            pass
        raise HTTPException(status_code=400, detail="Arquivo vazio.")

    return {
        "filename": base,
        "size_mb": round(total_bytes / (1024 * 1024), 2),
        "videos": list_input_videos()
    }


@app.post("/api/calibrate/auto")
def api_calibrate_auto(req: AutoCalibrateRequest):
    """Detecta automaticamente os 14 keypoints da quadra (IA) e calcula os 4 cantos da meia-quadra."""
    detector = get_court_detector()
    if not detector.is_available():
        raise HTTPException(status_code=404, detail="Peso models/model_tennis_court_det.pt não encontrado.")

    if req.source_type == "camera":
        cam_idx = int(req.source_id) if str(req.source_id).isdigit() else 0
        actual_id = str(cam_idx)
        cap = _open_camera_low_latency(cam_idx)
    else:
        videos = list_input_videos()
        vid_name = req.source_id if req.source_id in videos else (videos[0] if videos else "")
        if not vid_name:
            raise HTTPException(status_code=404, detail="Nenhum vídeo encontrado.")
        actual_id = vid_name
        cap = cv2.VideoCapture(os.path.join(VIDEOS_DIR, vid_name))
        total = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
        if total > 15:
            cap.set(cv2.CAP_PROP_POS_FRAMES, 10)

    ret, frame = cap.read()
    cap.release()
    if not ret or frame is None:
        raise HTTPException(status_code=400, detail="Não foi possível capturar frame para auto-calibração.")

    res = detector.detect_half_court(frame, side=req.side)
    if not res.get("ok") or len(res.get("pixel_points", [])) != 4:
        raise HTTPException(
            status_code=422,
            detail=f"A IA detectou apenas {res.get('detected_keypoints', 0)}/14 pontos nesta câmera. Ajuste os 4 cantos manualmente."
        )

    src_key = f"{req.source_type}:{actual_id}"
    cal = homography.calibrate(res["pixel_points"], width_m=8.23, length_m=11.885, source_key=src_key)
    storage.save_homography(cal)
    return {
        "ok": True,
        "detected_keypoints": res["detected_keypoints"],
        "mean_error_px": res["mean_error_px"],
        "homography": cal,
        "zones": {
            "basico": game_engine.get_zones("basico"),
            "medio": game_engine.get_zones("medio"),
            "avancado": game_engine.get_zones("avancado")
        }
    }


@app.post("/api/validate_point")
def api_validate_point(req: ValidatePointRequest):
    if not homography.is_calibrated():
        raise HTTPException(status_code=400, detail="Calibre os 4 pontos da quadra primeiro.")
    xm, ym, inside = homography.pixel_to_meters(req.u, req.v)
    zone_id = game_engine.find_zone_for_point(xm, ym, req.level) if inside else -1
    return {
        "u": round(req.u, 1),
        "v": round(req.v, 1),
        "x_m": xm,
        "y_m": ym,
        "inside_court": inside,
        "zone_id": zone_id
    }


def _ensure_default_calibration(w: int, h: int, source_key: str = ""):
    saved_cal = storage.load_homography()
    if saved_cal:
        homography.load_from_dict(saved_cal, source_key=source_key)
    if not homography.is_calibrated():
        default_pts = [
            [round(w * 0.22, 1), round(h * 0.88, 1)],
            [round(w * 0.78, 1), round(h * 0.88, 1)],
            [round(w * 0.68, 1), round(h * 0.25, 1)],
            [round(w * 0.32, 1), round(h * 0.25, 1)],
        ]
        cal = homography.calibrate(default_pts, source_key=source_key)
        storage.save_homography(cal)


def _compute_active_segments(
    raw_detections: list,
    all_events: list,
    total_frames: int,
    fps: float,
    padding_before_sec: float = 1.1,
    padding_after_sec: float = 1.4,
    merge_gap_sec: float = 2.4
) -> tuple:
    """
    Agrupa trechos onde a bola foi realmente detectada (clusters >= 3 detecções) + quiques confirmados,
    adiciona margem suave antes/depois e mescla lacunas curtas — idêntico ao filtro 'Só com bola' do iOS.
    """
    if total_frames <= 0 or fps <= 0:
        return [], 0.0

    total_dur = total_frames / float(fps)
    ball_times = [idx / float(fps) for idx, d in enumerate(raw_detections) if d and 1 in d]
    anchors = []

    c_start = None
    c_end = 0.0
    c_count = 0
    for t in ball_times:
        if c_start is not None:
            if (t - c_end) <= 0.65:
                c_end = t
                c_count += 1
            else:
                if c_count >= 3:
                    anchors.append((max(0.0, c_start - padding_before_sec), min(total_dur, c_end + padding_after_sec)))
                c_start = t
                c_end = t
                c_count = 1
        else:
            c_start = t
            c_end = t
            c_count = 1
    if c_start is not None and c_count >= 3:
        anchors.append((max(0.0, c_start - padding_before_sec), min(total_dur, c_end + padding_after_sec)))

    for ev in all_events:
        bt = ev.get("frame", 0) / float(fps)
        anchors.append((max(0.0, bt - 1.4), min(total_dur, bt + 1.6)))

    if not anchors:
        return [], 0.0

    anchors.sort(key=lambda x: x[0])
    merged = []
    cur_s, cur_e = anchors[0]
    for s, e in anchors[1:]:
        if s <= cur_e + merge_gap_sec:
            cur_e = max(cur_e, e)
        else:
            merged.append((cur_s, cur_e))
            cur_s, cur_e = s, e
    merged.append((cur_s, cur_e))

    segments = []
    total_active = 0.0
    for s, e in merged:
        sf = max(0, min(total_frames - 1, int(round(s * fps))))
        ef = max(sf, min(total_frames - 1, int(round(e * fps))))
        dur = max(0.0, e - s)
        total_active += dur
        segments.append({
            "start_frame": sf,
            "end_frame": ef,
            "start_sec": round(s, 2),
            "end_sec": round(e, 2)
        })
    return segments, round(total_active, 2)


def _draw_hawkeye_ball_trail(vis: np.ndarray, trail_pts: list, curr_pt, model_type: str):
    """
    Visual Hawk-Eye Minimal Pro:
      - Rastro ultrafino (1 -> 2.5 px, 7 frames) com degradê translúcido suave.
      - Micro-anel discreto na bola (raio 4 px) + micro-núcleo branco (sem círculo gigante).
      - WASB:   Amarelo-Lima Tênis (#D9F99D -> BGR 157, 249, 217)
      - YOLOv8: Ciano Broadcast   (#38BDF8 -> BGR 248, 189, 56)
    """
    is_wasb = (model_type == "wasb")
    accent_bgr = (157, 249, 217) if is_wasb else (248, 189, 56)

    n_pts = len(trail_pts)
    if n_pts >= 2:
        h, w = vis.shape[:2]
        xs = [p[0] for p in trail_pts]
        ys = [p[1] for p in trail_pts]
        pad = 8
        rx1, ry1 = max(0, min(xs) - pad), max(0, min(ys) - pad)
        rx2, ry2 = min(w, max(xs) + pad), min(h, max(ys) + pad)

        if rx2 > rx1 and ry2 > ry1:
            roi = vis[ry1:ry2, rx1:rx2]
            for k in range(1, n_pts):
                t = k / float(n_pts - 1)
                p1 = (trail_pts[k - 1][0] - rx1, trail_pts[k - 1][1] - ry1)
                p2 = (trail_pts[k][0] - rx1, trail_pts[k][1] - ry1)
                if np.hypot(p2[0] - p1[0], p2[1] - p1[1]) > 140:
                    continue

                seg_layer = roi.copy()
                thick = 1 if t < 0.55 else 2
                cv2.line(seg_layer, p1, p2, accent_bgr, thick, cv2.LINE_AA)
                alpha = 0.12 + 0.62 * (t ** 1.3)
                cv2.addWeighted(seg_layer, alpha, roi, 1.0 - alpha, 0, dst=roi)

    if curr_pt is not None:
        cx, cy = curr_pt
        cv2.circle(vis, (cx, cy), 4, accent_bgr, 1, cv2.LINE_AA)
        cv2.circle(vis, (cx, cy), 1, (255, 255, 255), -1, cv2.LINE_AA)


def _draw_hawkeye_bounces(vis: np.ndarray, all_events: list, curr_idx: int, fps: float, sx: float, sy: float):
    """
    Desenha quiques no padrão Hawk-Eye Minimal Pro:
      - Elipse achatada em perspectiva simulando a marca da bola no piso (Verde Esmeralda / Coral).
      - Pulso elíptico fino nos primeiros 0.45s do impacto.
      - Desvanece suavemente após ~2.2s para manter a quadra limpa (todos ficam salvos no Mapa 2D).
    """
    h, w = vis.shape[:2]
    safe_fps = max(fps, 15.0)
    for e in all_events:
        age_sec = (curr_idx - e["frame"]) / safe_fps
        if age_sec < -0.05 or age_sec > 2.2:
            continue

        fade = 1.0 if age_sec < 1.3 else max(0.0, 1.0 - (age_sec - 1.3) / 0.9)
        if fade <= 0.02:
            continue

        u = int(e["pixel_u"] * sx)
        v = int(e["pixel_v"] * sy)
        is_hit = e["is_hit"]
        col = (129, 185, 16) if is_hit else (113, 113, 248)  # Esmeralda / Coral em BGR

        pad = 32
        rx1, ry1 = max(0, u - pad), max(0, v - pad)
        rx2, ry2 = min(w, u + pad), min(h, v + pad)
        if rx2 > rx1 and ry2 > ry1:
            roi = vis[ry1:ry2, rx1:rx2]
            overlay = roi.copy()
            lu, lv = u - rx1, v - ry1

            # Pulso elíptico concêntrico sutil nos primeiros 0.45s
            if 0.0 <= age_sec <= 0.45:
                p = age_sec / 0.45
                prx = int(9 + p * 14)
                pry = int(4 + p * 6)
                cv2.ellipse(overlay, (lu, lv), (prx, pry), 0, 0, 360, col, 1, cv2.LINE_AA)
                cv2.addWeighted(overlay, (1.0 - p) * 0.70, roi, 1.0 - (1.0 - p) * 0.70, 0, dst=roi)
                overlay = roi.copy()

            # Elipse achatada da marca no piso
            cv2.ellipse(overlay, (lu, lv), (9, 4), 0, 0, 360, col, -1, cv2.LINE_AA)
            cv2.addWeighted(overlay, 0.34 * fade, roi, 1.0 - 0.34 * fade, 0, dst=roi)

            ring_layer = roi.copy()
            cv2.ellipse(ring_layer, (lu, lv), (9, 4), 0, 0, 360, col, 1, cv2.LINE_AA)
            cv2.circle(ring_layer, (lu, lv), 2, (255, 255, 255), -1, cv2.LINE_AA)
            cv2.addWeighted(ring_layer, 0.92 * fade, roi, 1.0 - 0.92 * fade, 0, dst=roi)

        # Micro-tag limpa '#N' acima da elipse
        if fade > 0.25:
            tag = f"#{e['shot_number']}"
            cv2.putText(
                vis, tag, (u - 9, max(14, v - 9)),
                cv2.FONT_HERSHEY_SIMPLEX, 0.42, (250, 250, 252), 1, cv2.LINE_AA
            )


def _run_video_session(req: StartTrainingRequest):
    """
    Analisa o vídeo como um todo (usando WASB ou YOLOv8), calcula quiques e estatísticas de zonas,
    dispara a popup 'Vídeo Analisado' e reproduz o vídeo anotado com rastro translúcido moderno.
    """
    model_type = (req.model_type or "wasb").lower()
    if model_type == "wasb" and not os.path.exists(WASB_MODEL_PATH):
        model_type = "yolo"

    vid_path = os.path.join(VIDEOS_DIR, req.source_id)
    cap = cv2.VideoCapture(vid_path)
    if not cap.isOpened():
        with training_state.lock:
            training_state.status_msg = "Erro ao abrir vídeo."
            training_state.active = False
            training_state.analyzing = False
            training_state.finished = True
        return

    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    total_frames = int(cap.get(cv2.CAP_PROP_FRAME_COUNT))
    w = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)) or 1920
    h = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT)) or 1080

    _ensure_default_calibration(w, h, source_key=f"video:{req.source_id}")

    model_label = "WASB" if model_type == "wasb" else "YOLOv8"
    with training_state.lock:
        training_state.fps = fps
        training_state.total_frames = max(1, total_frames)
        training_state.analyzing = True
        training_state.analysis_done = False
        training_state.status_msg = f"Verificando detecções ({model_label})..."

    os.makedirs(STUBS_DIR, exist_ok=True)
    video_stem = os.path.splitext(os.path.basename(vid_path))[0]
    model_stem = "wasb_tennis_best" if model_type == "wasb" else os.path.splitext(os.path.basename(MODEL_PATH))[0]
    stub_path = os.path.join(STUBS_DIR, f"{video_stem}_{model_stem}_detections.pkl")

    detections = None
    if os.path.exists(stub_path):
        try:
            with open(stub_path, "rb") as f:
                cached = pickle.load(f)
            if isinstance(cached, list) and len(cached) > 0 and abs(len(cached) - total_frames) <= 5:
                detections = cached
                total_frames = len(detections)
                with training_state.lock:
                    training_state.total_frames = total_frames
                    training_state.current_frame_idx = total_frames
        except Exception:
            detections = None

    # Se não houver stub salvo para este modelo, analisa frame a frame
    if detections is None:
        detections = []
        idx = 0

        if model_type == "wasb":
            wasb = get_wasb_tracker()
            wasb.reset()
            while not training_state.stop_requested:
                ret, frame = cap.read()
                if not ret or frame is None:
                    break
                ball_dict = wasb.detect_frame(frame)
                detections.append(ball_dict)
                idx += 1

                pct = min(100, int((idx / max(1, total_frames)) * 100))
                with training_state.lock:
                    training_state.current_frame_idx = idx
                    training_state.status_msg = f"Analisando com WASB... {pct}% ({idx}/{total_frames})"

                if idx % 8 == 0:
                    small = cv2.resize(frame, (640, 360))
                    cv2.putText(
                        small, f"WASB Analise: {pct}%", (20, 40),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.85, (129, 185, 16), 2, cv2.LINE_AA
                    )
                    ok, buf = cv2.imencode(".jpg", small, [int(cv2.IMWRITE_JPEG_QUALITY), 70])
                    if ok:
                        with training_state.lock:
                            training_state.latest_jpeg = buf.tobytes()
        else:
            tracker = get_tracker()
            prev_gray = None
            last_center = None
            last_det_idx = -999

            while not training_state.stop_requested:
                ret, frame = cap.read()
                if not ret or frame is None:
                    break

                curr_gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
                ball_dict = tracker.detect_frame(
                    frame,
                    curr_gray=curr_gray,
                    prev_gray=prev_gray,
                    last_center=last_center,
                    frames_since_last=(idx - last_det_idx)
                )
                if 1 in ball_dict:
                    x1, y1, x2, y2 = ball_dict[1]
                    last_center = ((x1 + x2) / 2.0, (y1 + y2) / 2.0)
                    last_det_idx = idx

                detections.append(ball_dict)
                prev_gray = curr_gray
                idx += 1

                pct = min(100, int((idx / max(1, total_frames)) * 100))
                with training_state.lock:
                    training_state.current_frame_idx = idx
                    training_state.status_msg = f"Analisando com YOLOv8... {pct}% ({idx}/{total_frames})"

                if idx % 8 == 0:
                    small = cv2.resize(frame, (640, 360))
                    cv2.putText(
                        small, f"YOLOv8 Analise: {pct}%", (20, 40),
                        cv2.FONT_HERSHEY_SIMPLEX, 0.85, (248, 189, 56), 2, cv2.LINE_AA
                    )
                    ok, buf = cv2.imencode(".jpg", small, [int(cv2.IMWRITE_JPEG_QUALITY), 70])
                    if ok:
                        with training_state.lock:
                            training_state.latest_jpeg = buf.tobytes()

        if not training_state.stop_requested and detections:
            try:
                with open(stub_path, "wb") as f:
                    pickle.dump(detections, f)
            except Exception:
                pass

    if training_state.stop_requested or not detections:
        cap.release()
        with training_state.lock:
            training_state.active = False
            training_state.analyzing = False
            training_state.finished = True
            training_state.status_msg = "Análise cancelada."
        return

    # Guarda detecções brutas para calcular segmentos ativos ("Só onde existe a bola")
    raw_detections_copy = list(detections)

    # Interpola posições e detecta quiques sem carregar o modelo YOLO caso já estivesse em cache
    bt_helper = BallTracker.__new__(BallTracker)
    detections = bt_helper.interpolate_ball_positions(detections, max_gap=12)
    raw_bounces = bt_helper.detect_bounces(detections)

    eval_result = game_engine.evaluate_bounces(
        raw_bounces, fps, req.level, req.target_zone, is_video_mode=True
    )
    all_events = eval_result["events"]
    active_segments, active_total_sec = _compute_active_segments(
        raw_detections_copy, all_events, total_frames, fps
    )

    # Registra a sessão completa no histórico do jogador
    storage.record_session(req.player, {
        "level": req.level,
        "target_zone": req.target_zone,
        "source": f"video:{req.source_id}",
        "score": eval_result["score"],
        "hits": eval_result["hits"],
        "misses": eval_result["misses"],
        "total_shots": eval_result["total_shots"],
        "accuracy": eval_result["accuracy"],
        "events": all_events
    })

    with training_state.lock:
        training_state.analyzing = False
        training_state.analysis_done = True
        training_state.score = eval_result["score"]
        training_state.hits = eval_result["hits"]
        training_state.misses = eval_result["misses"]
        training_state.accuracy = eval_result["accuracy"]
        training_state.events = all_events
        training_state.zone_stats = eval_result["zone_stats"]
        training_state.most_hits_summary = eval_result["most_hits_summary"]
        training_state.most_misses_summary = eval_result["most_misses_summary"]
        training_state.active_segments = active_segments
        training_state.active_total_sec = active_total_sec
        training_state.filter_ball_only = bool(active_segments)
        training_state.last_video_path = vid_path
        training_state.last_model_type = model_type
        training_state.last_detections = detections
        training_state.status_msg = "Vídeo Analisado! Reproduzindo visualização Hawk-Eye..."

    # Inicia a reprodução contínua do vídeo em alta definição (960x540)
    out_w, out_h = 960, 540
    sx, sy = out_w / float(w), out_h / float(h)
    poly_scaled = np.array(
        [[int(p[0] * sx), int(p[1] * sy)] for p in homography.pixel_points],
        dtype=np.int32
    ).reshape((-1, 1, 2))

    # Inicia no primeiro trecho com bola (ou 45 frames antes do 1º quique)
    start_idx = 0
    if active_segments:
        start_idx = active_segments[0]["start_frame"]
    elif all_events and all_events[0]["frame"] > 60:
        start_idx = max(0, all_events[0]["frame"] - 45)

    cap.set(cv2.CAP_PROP_POS_FRAMES, start_idx)
    curr_idx = start_idx
    frame_delay = 1.0 / max(fps, 20.0)

    while not training_state.stop_requested:
        with training_state.lock:
            seek_target = training_state.seek_frame
            paused = training_state.video_paused
            ball_only = training_state.filter_ball_only
            if seek_target >= 0:
                training_state.seek_frame = -1

        if seek_target >= 0:
            curr_idx = max(0, min(total_frames - 1, seek_target))
            cap.set(cv2.CAP_PROP_POS_FRAMES, curr_idx)

        if paused and seek_target < 0:
            time.sleep(0.04)
            continue

        # Filtro "Só onde existe a bola": pula tempos mortos automaticamente durante reprodução
        if ball_only and active_segments and seek_target < 0:
            inside_seg = any(seg["start_frame"] <= curr_idx <= seg["end_frame"] for seg in active_segments)
            if not inside_seg:
                next_seg = next((seg for seg in active_segments if seg["start_frame"] > curr_idx), None)
                curr_idx = next_seg["start_frame"] if next_seg else active_segments[0]["start_frame"]
                cap.set(cv2.CAP_PROP_POS_FRAMES, curr_idx)

        t0 = time.time()
        ret, frame = cap.read()
        if not ret or frame is None or curr_idx >= total_frames:
            curr_idx = active_segments[0]["start_frame"] if (ball_only and active_segments) else 0
            cap.set(cv2.CAP_PROP_POS_FRAMES, curr_idx)
            continue

        vis = cv2.resize(frame, (out_w, out_h))

        # Polígono discreto da quadra calibrada (branco translúcido minimalista)
        poly_overlay = vis.copy()
        cv2.polylines(poly_overlay, [poly_scaled], isClosed=True, color=(235, 240, 245), thickness=1, lineType=cv2.LINE_AA)
        cv2.addWeighted(poly_overlay, 0.28, vis, 0.72, 0, dst=vis)

        # Rastro ultrafino Hawk-Eye Minimal Pro (7 frames)
        trail_pts = []
        for t_idx in range(max(0, curr_idx - 6), curr_idx + 1):
            if t_idx < len(detections) and 1 in detections[t_idx]:
                bx1, by1, bx2, by2 = detections[t_idx][1]
                tcx = int(((bx1 + bx2) / 2.0) * sx)
                tcy = int(((by1 + by2) / 2.0) * sy)
                trail_pts.append((tcx, tcy))

        curr_pt = None
        if curr_idx < len(detections) and 1 in detections[curr_idx]:
            x1, y1, x2, y2 = detections[curr_idx][1]
            curr_pt = (int(((x1 + x2) / 2.0) * sx), int(((y1 + y2) / 2.0) * sy))

        _draw_hawkeye_ball_trail(vis, trail_pts, curr_pt, model_type)

        # Selo discreto no canto superior indicando modelo + modo Hawk-Eye
        badge_color = (157, 249, 217) if model_type == "wasb" else (248, 189, 56)
        badge_bg = vis[12:36, 14:134].copy()
        cv2.rectangle(badge_bg, (0, 0), (120, 24), (15, 15, 18), -1)
        cv2.addWeighted(badge_bg, 0.70, vis[12:36, 14:134], 0.30, 0, dst=vis[12:36, 14:134])
        cv2.circle(vis, (26, 24), 3, badge_color, -1, cv2.LINE_AA)
        cv2.putText(vis, f"{model_label} PRO", (36, 28), cv2.FONT_HERSHEY_SIMPLEX, 0.45, (245, 245, 248), 1, cv2.LINE_AA)

        # Quiques no estilo Hawk-Eye Minimal Pro (elipse no piso com desvanecimento após ~2.2s)
        _draw_hawkeye_bounces(vis, all_events, curr_idx, fps, sx, sy)

        ok, buf = cv2.imencode(".jpg", vis, [int(cv2.IMWRITE_JPEG_QUALITY), 84])
        with training_state.lock:
            training_state.current_frame_idx = curr_idx + 1
            if ok:
                training_state.latest_jpeg = buf.tobytes()

        curr_idx += 1
        elapsed = time.time() - t0
        time.sleep(max(0.002, frame_delay - elapsed))

    cap.release()
    with training_state.lock:
        training_state.active = False
        training_state.finished = True
        training_state.status_msg = "Sessão finalizada!"


def _run_camera_session(req: StartTrainingRequest):
    """
    Arquitetura Produtor-Consumidor (2 Threads) para Câmera Ao Vivo:
      - Thread Principal (Produtor / Stream 30 FPS): Lê frames continuamente com buffer=1
        e transmite o vídeo liso sem esperar a CPU terminar a inferência do YOLO.
      - Thread Secundária (Consumidor / Worker YOLO): Pega sempre o quadro mais recente,
        executa o YOLO em imgsz=480 e avalia quiques numa janela deslizante curta (40 frames).
    """
    cam_idx = int(req.source_id) if str(req.source_id).isdigit() else 0
    cap = _open_camera_low_latency(cam_idx)
    if not cap.isOpened():
        with training_state.lock:
            training_state.status_msg = f"Não foi possível abrir a Câmera {cam_idx}."
            training_state.active = False
            training_state.finished = True
        return

    fps = cap.get(cv2.CAP_PROP_FPS) or 30.0
    if fps <= 1.0 or fps > 120.0:
        fps = 30.0

    with training_state.lock:
        training_state.fps = fps
        training_state.analyzing = False
        training_state.analysis_done = False
        training_state.status_msg = f"Ao vivo a 30 FPS (Câmera {cam_idx}) — Inicializando YOLO..."

    cam_lock = threading.Lock()
    cam_shared = {
        "latest_frame": None,
        "frame_seq": 0,
        "last_bbox": None,
        "last_det_time": 0.0,
        "yolo_fps": 0.0,
        "running": True
    }

    def _yolo_live_worker():
        tracker = get_tracker()
        with training_state.lock:
            if not training_state.stop_requested:
                training_state.status_msg = f"Capturando ao vivo (Câmera {cam_idx})..."

        prev_gray = None
        last_center = None
        last_det_seq = -999
        last_processed_seq = -1

        # Janela deslizante curta (máx. 40 detecções) para manter o Pandas instantâneo (< 1 ms)
        WINDOW_SIZE = 40
        detections_window = []
        yolo_step_idx = 0
        accumulated_bounces = []
        last_bounce_step = -999

        while not training_state.stop_requested and cam_shared["running"]:
            with cam_lock:
                frame_ref = cam_shared["latest_frame"]
                seq = cam_shared["frame_seq"]

            if frame_ref is None or seq == last_processed_seq:
                time.sleep(0.005)
                continue

            t_y0 = time.perf_counter()
            work_frame = frame_ref.copy()
            last_processed_seq = seq

            curr_gray = cv2.cvtColor(work_frame, cv2.COLOR_BGR2GRAY)
            frames_gap = max(1, yolo_step_idx - last_det_seq)
            ball_dict = tracker.detect_frame(
                work_frame,
                curr_gray=curr_gray,
                prev_gray=prev_gray,
                last_center=last_center,
                frames_since_last=frames_gap,
                imgsz=480
            )
            prev_gray = curr_gray
            yolo_step_idx += 1

            now_t = time.time()
            dt_yolo = max(0.001, time.perf_counter() - t_y0)

            with cam_lock:
                cam_shared["yolo_fps"] = round(1.0 / dt_yolo, 1)
                if 1 in ball_dict:
                    x1, y1, x2, y2 = ball_dict[1]
                    last_center = ((x1 + x2) / 2.0, (y1 + y2) / 2.0)
                    last_det_seq = yolo_step_idx
                    cam_shared["last_bbox"] = [x1, y1, x2, y2]
                    cam_shared["last_det_time"] = now_t
                elif (now_t - cam_shared["last_det_time"]) > 0.35:
                    cam_shared["last_bbox"] = None

            detections_window.append(ball_dict)
            if len(detections_window) > WINDOW_SIZE:
                detections_window.pop(0)

            # Avalia quiques apenas sobre a janela deslizante de 40 itens
            if len(detections_window) >= 9 and yolo_step_idx % 2 == 0:
                interp = tracker.interpolate_ball_positions(detections_window, max_gap=6)
                window_bounces = tracker.detect_bounces(interp, min_drop_px=5.0, min_rise_px=4.0, cooldown_frames=6)
                offset = yolo_step_idx - len(detections_window)
                new_bounce_added = False
                for wb in window_bounces:
                    global_step = offset + int(wb["frame"])
                    if (global_step - last_bounce_step) >= 8:
                        last_bounce_step = global_step
                        accumulated_bounces.append({
                            "frame": int(seq),
                            "x": wb["x"],
                            "y": wb["y"]
                        })
                        new_bounce_added = True

                if new_bounce_added:
                    eval_result = game_engine.evaluate_bounces(
                        accumulated_bounces, fps, req.level, req.target_zone, is_video_mode=False
                    )
                    with training_state.lock:
                        training_state.hits = eval_result["hits"]
                        training_state.misses = eval_result["misses"]
                        training_state.score = eval_result["score"]
                        training_state.accuracy = eval_result["accuracy"]
                        training_state.events = eval_result["events"]
                        training_state.zone_stats = eval_result["zone_stats"]
                        training_state.most_hits_summary = eval_result["most_hits_summary"]
                        training_state.most_misses_summary = eval_result["most_misses_summary"]

    yolo_thread = threading.Thread(target=_yolo_live_worker, daemon=True)
    yolo_thread.start()

    idx = 0
    out_w, out_h = 854, 480

    while not training_state.stop_requested:
        ret, frame = cap.read()
        if not ret or frame is None:
            time.sleep(0.01)
            continue

        h, w = frame.shape[:2]
        if idx == 0:
            _ensure_default_calibration(w, h, source_key=f"camera:{cam_idx}")

        idx += 1
        with cam_lock:
            cam_shared["latest_frame"] = frame
            cam_shared["frame_seq"] = idx
            active_bbox = cam_shared["last_bbox"]

        sx, sy = out_w / float(w), out_h / float(h)
        vis = cv2.resize(frame, (out_w, out_h))

        poly_pts = np.array(
            [[int(p[0] * sx), int(p[1] * sy)] for p in homography.pixel_points],
            dtype=np.int32
        ).reshape((-1, 1, 2))
        cv2.polylines(vis, [poly_pts], isClosed=True, color=(255, 190, 40), thickness=2, lineType=cv2.LINE_AA)

        # Desenha a posição mais recente da bola no padrão Hawk-Eye Minimal Pro
        if active_bbox is not None:
            x1, y1, x2, y2 = active_bbox
            cx, cy = int(((x1 + x2) / 2.0) * sx), int(((y1 + y2) / 2.0) * sy)
            cv2.circle(vis, (cx, cy), 4, (157, 249, 217), 1, cv2.LINE_AA)
            cv2.circle(vis, (cx, cy), 1, (255, 255, 255), -1, cv2.LINE_AA)

        # Desenha quiques recentes no padrão Hawk-Eye Minimal Pro (desvanece após ~2.2s)
        with training_state.lock:
            live_events = list(training_state.events)

        _draw_hawkeye_bounces(vis, live_events, idx, fps, sx, sy)

        ok, buf = cv2.imencode(".jpg", vis, [int(cv2.IMWRITE_JPEG_QUALITY), 75])
        with training_state.lock:
            training_state.current_frame_idx = idx
            if ok:
                training_state.latest_jpeg = buf.tobytes()

    cam_shared["running"] = False
    cap.release()
    with training_state.lock:
        training_state.active = False
        training_state.finished = True
        training_state.status_msg = "Treino encerrado!"
        storage.record_session(req.player, {
            "level": req.level,
            "target_zone": req.target_zone,
            "source": f"camera:{cam_idx}",
            "score": training_state.score,
            "hits": training_state.hits,
            "misses": training_state.misses,
            "total_shots": training_state.hits + training_state.misses,
            "accuracy": training_state.accuracy,
            "events": training_state.events
        })


@app.post("/api/training/start")
def api_training_start(req: StartTrainingRequest):
    with training_state.lock:
        if training_state.active:
            training_state.stop_requested = True

    time.sleep(0.12)
    storage.get_or_create_profile(req.player)

    with training_state.lock:
        training_state.reset()
        training_state.active = True
        training_state.player = req.player.strip() or "Jogador"
        training_state.level = req.level
        training_state.target_zone = req.target_zone
        training_state.source_type = req.source_type
        training_state.source_id = req.source_id

    target_fn = _run_camera_session if req.source_type == "camera" else _run_video_session
    t = threading.Thread(target=target_fn, args=(req,), daemon=True)
    t.start()
    return {"started": True}


@app.post("/api/training/video_control")
def api_video_control(req: VideoControlRequest):
    with training_state.lock:
        if req.action == "toggle_pause":
            training_state.video_paused = not training_state.video_paused
        elif req.action == "restart":
            if training_state.filter_ball_only and training_state.active_segments:
                training_state.seek_frame = training_state.active_segments[0]["start_frame"]
            else:
                training_state.seek_frame = 0
            training_state.video_paused = False
        elif req.action == "seek":
            training_state.seek_frame = max(0, req.frame)
        elif req.action == "toggle_ball_only":
            training_state.filter_ball_only = not training_state.filter_ball_only
        return {
            "paused": training_state.video_paused,
            "filter_ball_only": training_state.filter_ball_only
        }


@app.post("/api/training/export_highlights")
def api_export_highlights(req: ExportHighlightsRequest):
    """Exporta um arquivo .mp4 contendo exclusivamente os segmentos onde existe bola (sem tempos mortos)."""
    with training_state.lock:
        vid_path = training_state.last_video_path
        segments = list(training_state.active_segments)
        detections = list(training_state.last_detections)
        all_events = list(training_state.events)
        model_type = training_state.last_model_type or "wasb"
        fps = training_state.fps or 30.0

    if not vid_path or not os.path.exists(vid_path):
        raise HTTPException(status_code=404, detail="Nenhum vídeo analisado disponível para exportar.")
    if not segments:
        raise HTTPException(status_code=400, detail="Nenhum trecho com bola detectado neste vídeo.")

    cap = cv2.VideoCapture(vid_path)
    if not cap.isOpened():
        raise HTTPException(status_code=500, detail="Não foi possível abrir o vídeo original.")

    w = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH)) or 1280
    h = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT)) or 720
    out_fps = cap.get(cv2.CAP_PROP_FPS) or fps or 30.0

    export_dir = os.path.join(APP_PC_DIR, "data", "exports")
    os.makedirs(export_dir, exist_ok=True)
    stem = os.path.splitext(os.path.basename(vid_path))[0]
    out_name = f"TopTraining_Lances_{stem}.mp4"
    out_path = os.path.join(export_dir, out_name)

    fourcc = cv2.VideoWriter_fourcc(*"mp4v")
    writer = cv2.VideoWriter(out_path, fourcc, out_fps, (w, h))

    poly_pts = None
    if req.with_overlay and homography.is_calibrated():
        poly_pts = np.array(
            [[int(p[0]), int(p[1])] for p in homography.pixel_points],
            dtype=np.int32
        ).reshape((-1, 1, 2))

    frames_written = 0
    for seg in segments:
        sf, ef = seg["start_frame"], seg["end_frame"]
        cap.set(cv2.CAP_PROP_POS_FRAMES, sf)
        for f_idx in range(sf, ef + 1):
            ret, frame = cap.read()
            if not ret or frame is None:
                break
            if req.with_overlay:
                if poly_pts is not None:
                    ov = frame.copy()
                    cv2.polylines(ov, [poly_pts], isClosed=True, color=(235, 240, 245), thickness=1, lineType=cv2.LINE_AA)
                    cv2.addWeighted(ov, 0.28, frame, 0.72, 0, dst=frame)
                trail_pts = []
                for t_idx in range(max(0, f_idx - 6), f_idx + 1):
                    if t_idx < len(detections) and 1 in detections[t_idx]:
                        bx1, by1, bx2, by2 = detections[t_idx][1]
                        trail_pts.append((int((bx1 + bx2) / 2.0), int((by1 + by2) / 2.0)))
                curr_pt = trail_pts[-1] if (f_idx < len(detections) and 1 in detections[f_idx]) else None
                _draw_hawkeye_ball_trail(frame, trail_pts, curr_pt, model_type)
                _draw_hawkeye_bounces(frame, all_events, f_idx, out_fps, 1.0, 1.0)
            writer.write(frame)
            frames_written += 1

    cap.release()
    writer.release()

    if frames_written == 0 or not os.path.exists(out_path):
        raise HTTPException(status_code=500, detail="Falha ao gerar arquivo de lances.")

    return FileResponse(out_path, media_type="video/mp4", filename=out_name)


@app.post("/api/training/stop")
def api_training_stop():
    with training_state.lock:
        training_state.stop_requested = True
    return {"stopping": True}


@app.get("/api/training/status")
def api_training_status():
    with training_state.lock:
        fps = training_state.fps or 30.0
        duration_sec = round(training_state.total_frames / max(fps, 1.0), 2) if training_state.total_frames > 0 else 0.0
        return {
            "active": training_state.active,
            "analyzing": training_state.analyzing,
            "analysis_done": training_state.analysis_done,
            "paused": training_state.video_paused,
            "finished": training_state.finished,
            "status_msg": training_state.status_msg,
            "player": training_state.player,
            "level": training_state.level,
            "target_zone": training_state.target_zone,
            "source_type": training_state.source_type,
            "current_frame": training_state.current_frame_idx,
            "total_frames": training_state.total_frames,
            "fps": fps,
            "duration_sec": duration_sec,
            "filter_ball_only": training_state.filter_ball_only,
            "active_segments": training_state.active_segments,
            "active_total_sec": training_state.active_total_sec,
            "score": training_state.score,
            "hits": training_state.hits,
            "misses": training_state.misses,
            "total_shots": training_state.hits + training_state.misses,
            "accuracy": training_state.accuracy,
            "events": training_state.events,
            "zone_stats": training_state.zone_stats,
            "most_hits_summary": training_state.most_hits_summary,
            "most_misses_summary": training_state.most_misses_summary
        }


def _mjpeg_generator():
    last_sent_jpg = None
    while True:
        with training_state.lock:
            jpg = training_state.latest_jpeg
            active = training_state.active
        if jpg is not None and jpg is not last_sent_jpg:
            last_sent_jpg = jpg
            yield (
                b"--frame\r\n"
                b"Content-Type: image/jpeg\r\n\r\n" + jpg + b"\r\n"
            )
        if not active and jpg is not None:
            break
        time.sleep(0.015)


@app.get("/api/training/video_feed")
def api_video_feed():
    return StreamingResponse(
        _mjpeg_generator(),
        media_type="multipart/x-mixed-replace; boundary=frame"
    )


@app.get("/api/ranking")
def api_ranking():
    return storage.get_ranking()


@app.post("/api/shutdown")
def api_shutdown():
    """Encerra a sessão ativa e desliga o servidor do aplicativo."""
    with training_state.lock:
        training_state.stop_requested = True

    def _kill():
        time.sleep(0.4)
        os._exit(0)

    threading.Thread(target=_kill, daemon=True).start()
    return {"shutdown": True}


def main():
    port = 8000
    url = f"http://127.0.0.1:{port}/?v={int(time.time())}"
    print(f"Iniciando Top Training em {url} ...")
    threading.Timer(1.2, lambda: webbrowser.open(url)).start()
    uvicorn.run(app, host="127.0.0.1", port=port, log_level="info")


if __name__ == "__main__":
    main()
