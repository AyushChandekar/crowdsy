"""LSTM-based crowd density prediction model.

Architecture (per SRS):
    Input shape : (12, 1) -- 12 previous density readings
    Layer 1     : LSTM with 64 units
    Layer 2     : Dropout 0.2
    Layer 3     : Dense 32, ReLU
    Output      : Dense 1, Linear
    Optimiser   : Adam
    Loss        : MSE
    Epochs      : 100
    Target MSE  : 0.018
"""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Optional

import numpy as np
from sklearn.preprocessing import MinMaxScaler

logger = logging.getLogger(__name__)

SEQ_LENGTH = 12


class CrowdLSTMModel:
    """LSTM model that predicts the next crowd-density value from 12 prior readings."""

    def __init__(self) -> None:
        self.seq_length: int = SEQ_LENGTH
        self.scaler: MinMaxScaler = MinMaxScaler(feature_range=(0, 1))
        self._model = None  # lazy import to keep module loadable without TF
        self._is_fitted: bool = False
        self.build_model()

    # ── Model construction ──────────────────────────────────────────────

    def build_model(self):
        """Create the Keras Sequential LSTM architecture."""
        # Import inside method so the rest of the package stays usable when
        # TensorFlow is not installed (e.g. during lightweight tests).
        from tensorflow.keras.layers import LSTM, Dense, Dropout  # type: ignore[import-untyped]
        from tensorflow.keras.models import Sequential  # type: ignore[import-untyped]

        model = Sequential(
            [
                LSTM(64, input_shape=(self.seq_length, 1)),
                Dropout(0.2),
                Dense(32, activation="relu"),
                Dense(1, activation="linear"),
            ]
        )
        model.compile(optimizer="adam", loss="mse")
        self._model = model
        logger.info("LSTM model built  --  params=%s", model.count_params())
        return model

    # ── Data preparation ────────────────────────────────────────────────

    @staticmethod
    def _prepare_sequences(
        data: np.ndarray, seq_length: int = SEQ_LENGTH
    ) -> tuple[np.ndarray, np.ndarray]:
        """Sliding-window transform: turns a 1-D series into (X, y) pairs.

        Parameters
        ----------
        data:
            1-D array of normalised density values.
        seq_length:
            Number of past observations per sample (default 12).

        Returns
        -------
        X : ndarray, shape (n_samples, seq_length, 1)
        y : ndarray, shape (n_samples,)
        """
        xs: list[np.ndarray] = []
        ys: list[float] = []
        for i in range(len(data) - seq_length):
            xs.append(data[i : i + seq_length])
            ys.append(data[i + seq_length])
        X = np.array(xs).reshape(-1, seq_length, 1)
        y = np.array(ys)
        return X, y

    # ── Training ────────────────────────────────────────────────────────

    def train(
        self,
        density_history: list[float],
        epochs: int = 100,
        batch_size: int = 32,
        validation_split: float = 0.2,
        verbose: int = 0,
    ) -> dict:
        """Pre-process *density_history* into sequences, split 80/20, and train.

        Parameters
        ----------
        density_history:
            Raw density readings in chronological order (length > seq_length).
        epochs:
            Training epochs (default 100 per SRS).
        batch_size:
            Mini-batch size.
        validation_split:
            Fraction of data reserved for validation (default 0.2 -> 80/20).
        verbose:
            Keras verbosity flag.

        Returns
        -------
        dict with ``train_loss``, ``val_loss``, ``epochs_run``.
        """
        if len(density_history) <= self.seq_length:
            raise ValueError(
                f"Need more than {self.seq_length} readings; got {len(density_history)}"
            )

        data = np.array(density_history, dtype=np.float64).reshape(-1, 1)
        scaled = self.scaler.fit_transform(data).flatten()

        X, y = self._prepare_sequences(scaled, self.seq_length)

        # 80 / 20 split (chronological, no shuffle)
        split_idx = int(len(X) * (1 - validation_split))
        X_train, X_val = X[:split_idx], X[split_idx:]
        y_train, y_val = y[:split_idx], y[split_idx:]

        history = self._model.fit(
            X_train,
            y_train,
            epochs=epochs,
            batch_size=batch_size,
            validation_data=(X_val, y_val),
            verbose=verbose,
        )

        self._is_fitted = True

        final_train_loss = history.history["loss"][-1]
        final_val_loss = history.history["val_loss"][-1]
        logger.info(
            "Training complete  --  train_mse=%.5f  val_mse=%.5f",
            final_train_loss,
            final_val_loss,
        )
        return {
            "train_loss": float(final_train_loss),
            "val_loss": float(final_val_loss),
            "epochs_run": len(history.history["loss"]),
        }

    # ── Prediction ──────────────────────────────────────────────────────

    def predict(self, recent_readings: list[float]) -> float:
        """Predict the next density value from the most recent 12 readings.

        Parameters
        ----------
        recent_readings:
            The last *seq_length* density values in chronological order.

        Returns
        -------
        Predicted density (inverse-scaled back to original range).
        """
        if not self._is_fitted:
            raise RuntimeError("Model has not been trained yet; call train() first.")

        if len(recent_readings) < self.seq_length:
            raise ValueError(
                f"Need at least {self.seq_length} readings; got {len(recent_readings)}"
            )

        # Take only the last seq_length values
        window = np.array(recent_readings[-self.seq_length :], dtype=np.float64).reshape(-1, 1)
        scaled = self.scaler.transform(window).flatten()

        X = scaled.reshape(1, self.seq_length, 1)
        pred_scaled = self._model.predict(X, verbose=0)[0, 0]

        # Inverse-scale
        pred = self.scaler.inverse_transform([[pred_scaled]])[0, 0]
        return float(pred)

    # ── Persistence ─────────────────────────────────────────────────────

    def save_model(self, path: str | Path) -> None:
        """Save Keras model weights and scaler state."""
        import pickle

        path = Path(path)
        path.mkdir(parents=True, exist_ok=True)

        self._model.save(str(path / "lstm_model.keras"))

        with open(path / "scaler.pkl", "wb") as fh:
            pickle.dump(self.scaler, fh)
        logger.info("Model saved to %s", path)

    def load_model(self, path: str | Path) -> None:
        """Restore Keras model weights and scaler state."""
        import pickle

        from tensorflow.keras.models import load_model as keras_load  # type: ignore[import-untyped]

        path = Path(path)

        self._model = keras_load(str(path / "lstm_model.keras"))

        with open(path / "scaler.pkl", "rb") as fh:
            self.scaler = pickle.load(fh)  # noqa: S301
        self._is_fitted = True
        logger.info("Model loaded from %s", path)
