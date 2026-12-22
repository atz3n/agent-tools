FROM python:3.14-alpine
COPY pyproject.toml /app/pyproject.toml
RUN pip install --no-cache-dir $(python3 -c "import tomllib; print(' '.join(tomllib.load(open('/app/pyproject.toml','rb'))['project']['dependencies']))")
COPY tasks_server/ /app/tasks_server/
COPY ui/ /app/ui/
WORKDIR /app
CMD ["python3", "-m", "tasks_server.server"]
