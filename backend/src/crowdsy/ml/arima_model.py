"""ARIMA-based crowd density prediction model.

Captures linear trends and seasonal components in density time-series data.
Uses ``statsmodels`` for model fitting and forecasting.
"""

from __future__ import annotations

import itertools
import logging
import warnings
from typing import Optional

import numpy as np

logger = logging.getLogger(__name__)


class CrowdARIMAModel:
    """ARIMA model for crowd-density forecasting.

    Parameters
    ----------
    order:
        (p, d, q) tuple for the ARIMA model.  Defaults to (1, 1, 1).
    """

    def __init__(self, order: tuple[int, int, int] = (1, 1, 1)) -> None:
        self.order = order
        self._model_fit = None  # statsmodels ARIMAResultsWrapper
        self._training_data: Optional[np.ndarray] = None

    # ── Training ────────────────────────────────────────────────────────

    def train(self, density_series: list[float]) -> dict:
        """Fit an ARIMA model on the supplied density time-series.

        Parameters
        ----------
        density_series:
            Chronologically ordered density readings (minimum length
            ``max(p, d, q) + d + 2`` to allow differencing + estimation).

        Returns
        -------
        dict with ``aic``, ``bic``, ``order``.
        """
        from statsmodels.tsa.arima.model import ARIMA  # type: ignore[import-untyped]

        data = np.array(density_series, dtype=np.float64)
        if len(data) < sum(self.order) + 2:
            raise ValueError(
                f"Need at least {sum(self.order) + 2} observations; got {len(data)}"
            )

        self._training_data = data

        with warnings.catch_warnings():
            warnings.simplefilter("ignore")
            model = ARIMA(data, order=self.order)
            self._model_fit = model.fit()

        aic = float(self._model_fit.aic)
        bic = float(self._model_fit.bic)
        logger.info(
            "ARIMA%s fitted  --  AIC=%.3f  BIC=%.3f",
            self.order,
            aic,
            bic,
        )
        return {"aic": aic, "bic": bic, "order": self.order}

    # ── Prediction ──────────────────────────────────────────────────────

    def predict(self, steps: int = 1) -> list[float]:
        """Forecast the next *steps* density values.

        Parameters
        ----------
        steps:
            Number of future time-steps to predict (default 1).

        Returns
        -------
        List of predicted density floats.
        """
        if self._model_fit is None:
            raise RuntimeError("Model has not been trained yet; call train() first.")
        if steps < 1:
            raise ValueError("steps must be >= 1")

        forecast = self._model_fit.forecast(steps=steps)
        predictions = [float(v) for v in forecast]
        return predictions

    # ── Auto-order selection ────────────────────────────────────────────

    @staticmethod
    def auto_order(
        data: list[float],
        max_p: int = 3,
        max_d: int = 3,
        max_q: int = 3,
    ) -> tuple[int, int, int]:
        """Find the best (p, d, q) order by minimising AIC.

        Performs a grid search with *p*, *d*, *q* each ranging from 0
        to the respective *max_** bound (inclusive).

        Parameters
        ----------
        data:
            Time-series observations.
        max_p, max_d, max_q:
            Upper bound (inclusive) for each ARIMA hyper-parameter.

        Returns
        -------
        Tuple ``(p, d, q)`` with the lowest AIC among successfully fitted
        models.
        """
        from statsmodels.tsa.arima.model import ARIMA  # type: ignore[import-untyped]

        series = np.array(data, dtype=np.float64)

        best_aic = np.inf
        best_order: tuple[int, int, int] = (1, 1, 1)  # safe fallback

        for p, d, q in itertools.product(
            range(max_p + 1), range(max_d + 1), range(max_q + 1)
        ):
            # Skip trivial model (0,0,0) -- it has no parameters
            if p == 0 and d == 0 and q == 0:
                continue

            # Ensure enough data for the given order
            min_len = p + d + q + d + 2
            if len(series) < min_len:
                continue

            try:
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore")
                    model = ARIMA(series, order=(p, d, q))
                    fit = model.fit()
                    aic = fit.aic
                if aic < best_aic:
                    best_aic = aic
                    best_order = (p, d, q)
            except Exception:  # noqa: BLE001
                # Some orders may fail to converge -- that is expected.
                continue

        logger.info("auto_order selected %s with AIC=%.3f", best_order, best_aic)
        return best_order
