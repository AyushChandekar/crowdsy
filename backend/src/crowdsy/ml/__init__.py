"""Machine-learning and computer-vision modules for crowd analytics."""

from crowdsy.ml.arima_model import CrowdARIMAModel
from crowdsy.ml.route_engine import RouteEngine

# Heavy imports (TensorFlow, OpenCV) are lazy -- import them explicitly
# when needed to keep startup fast:
#   from crowdsy.ml.lstm_model import CrowdLSTMModel
#   from crowdsy.ml.opencv_detector import CrowdDetector

__all__ = [
    "CrowdARIMAModel",
    "RouteEngine",
]
