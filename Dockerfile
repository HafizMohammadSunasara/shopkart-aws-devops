FROM node:22-alpine AS ui
WORKDIR /src
COPY store.js .
RUN npm install react@18.3.1 react-dom@18.3.1 esbuild@0.25.5 && ./node_modules/.bin/esbuild store.js --bundle --minify --outfile=bundle.js
FROM python:3.12-slim
WORKDIR /srv
RUN pip install --no-cache-dir fastapi==0.115.12 uvicorn==0.34.2 "psycopg[binary]==3.2.9" httpx==0.28.1
COPY app.py test_app.py ./
COPY web web
COPY --from=ui /src/bundle.js web/
USER 10001
RUN python test_app.py
CMD ["uvicorn","app:app","--host","0.0.0.0","--port","8000"]
