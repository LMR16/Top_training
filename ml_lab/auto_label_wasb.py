import csv
import os
import sys
import cv2

ROOT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
if ROOT_DIR not in sys.path:
    sys.path.insert(0, ROOT_DIR)

from trackers.ball_tracker import BallTracker

def export_video_labels(video_name: str):
    vid_path = os.path.join(ROOT_DIR, "src", "input_videos", video_name)
    model_path = os.path.join(ROOT_DIR, "models", "yolov8_best_2.pt")
    out_dir = os.path.join(ROOT_DIR, "ml_lab", "datasets")
    os.makedirs(out_dir, exist_ok=True)

    cap = cv2.VideoCapture(vid_path)
    if not cap.isOpened():
        print(f"Erro ao abrir {vid_path}")
        return

    w = int(cap.get(cv2.CAP_PROP_FRAME_WIDTH))
    h = int(cap.get(cv2.CAP_PROP_FRAME_HEIGHT))
    tracker = BallTracker(model_path)

    detections = []
    prev_gray = None
    last_center = None
    last_det_idx = -999
    idx = 0

    while True:
        ret, frame = cap.read()
        if not ret or frame is None:
            break
        curr_gray = cv2.cvtColor(frame, cv2.COLOR_BGR2GRAY)
        det = tracker.detect_frame(
            frame,
            curr_gray=curr_gray,
            prev_gray=prev_gray,
            last_center=last_center,
            frames_since_last=(idx - last_det_idx),
        )
        if 1 in det:
            x1, y1, x2, y2 = det[1]
            last_center = ((x1 + x2) / 2.0, (y1 + y2) / 2.0)
            last_det_idx = idx
        detections.append(det)
        prev_gray = curr_gray
        idx += 1

    cap.release()
    interp = tracker.interpolate_ball_positions(detections, max_gap=10)

    stem = os.path.splitext(video_name)[0]
    csv_path = os.path.join(out_dir, f"{stem}_wasb_labels.csv")
    with open(csv_path, "w", newline="", encoding="utf-8") as f:
        writer = csv.writer(f)
        writer.writerow(["frame", "visibility", "x", "y", "x_norm", "y_norm"])
        for f_idx, d in enumerate(interp):
            if 1 in d:
                x1, y1, x2, y2 = d[1]
                cx = round((x1 + x2) / 2.0, 2)
                cy = round((y1 + y2) / 2.0, 2)
                writer.writerow([f_idx, 1, cx, cy, round(cx / w, 6), round(cy / h, 6)])
            else:
                writer.writerow([f_idx, 0, -1, -1, -1, -1])

    print(f"CSV WASB gerado ({idx} frames): {csv_path}")

if __name__ == "__main__":
    vid_dir = os.path.join(ROOT_DIR, "src", "input_videos")
    for fname in sorted(os.listdir(vid_dir)):
        if fname.lower().endswith((".mp4", ".mov", ".avi")):
            export_video_labels(fname)
