FROM python:3.12-slim
COPY ops/requirements.txt /requirements-ops.txt
RUN pip install --no-cache-dir -r /requirements-ops.txt
ENV PYTHONDONTWRITEBYTECODE=1
ENV PYTHONPATH=/tests
WORKDIR /tests
CMD ["pytest", "-v", "ops"]
