FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .

# Cloud Run sets $PORT at runtime; default 8080 covers local `docker run`.
ENV PORT=8080
EXPOSE 8080

# gunicorn, not the Flask dev server, since this also runs on Cloud Run.
# Single worker process, multiple threads: the /stats hit-counter lives in
# process memory, so it must stay one process to count correctly. Threads
# still give real concurrency here since time.sleep() releases the GIL.
CMD exec gunicorn --bind :$PORT --workers 1 --threads 8 --timeout 30 app:app
