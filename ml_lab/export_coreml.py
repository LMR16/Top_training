import os
from ultralytics import YOLO

ROOT_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
model_path = os.path.join(ROOT_DIR, "models", "yolov8_best_2.pt")
if not os.path.exists(model_path):
    model_path = os.path.join(ROOT_DIR, "models", "yolov8_best.pt")

print(f"Carregando {model_path}...")
model = YOLO(model_path)

# Exporta em FP16 otimizado para Apple Neural Engine com NMS embutido
exported = model.export(format="coreml", imgsz=640, half=True, nms=True)
print(f"Pacote CoreML pronto para Xcode/Swift: {exported}")
