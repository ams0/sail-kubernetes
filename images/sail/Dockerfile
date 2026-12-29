# syntax=docker/dockerfile:1
# Community image for Sail, built from the official `pysail` wheel on PyPI.
# The Python minor version must match the client's when you use Python UDFs.
ARG PYTHON_VERSION=3.12
FROM python:${PYTHON_VERSION}-slim

COPY requirements.txt /tmp/requirements.txt
# pyspark-client is only published as a source distribution.
RUN python3 -m pip install --no-cache-dir --require-hashes \
      --only-binary :all: --no-binary pyspark-client -r /tmp/requirements.txt \
    && rm /tmp/requirements.txt \
    && sail spark server --help >/dev/null

ENV HOME=/tmp PYTHONUNBUFFERED=1
WORKDIR /tmp
USER 65532:65532
EXPOSE 50051
ENTRYPOINT ["sail"]
