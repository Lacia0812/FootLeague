FROM python:3.10.11-slim
WORKDIR /app
ENV PYTHONUNBUFFERED=1
COPY workers/scheduler/requirements.lock ./requirements.lock
RUN pip install --no-cache-dir --timeout 120 -r requirements.lock
COPY workers/scheduler/worker.py workers/scheduler/solver.py ./
USER 65534:65534
EXPOSE 8001
CMD ["python", "worker.py"]
