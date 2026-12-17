# Build Flutter Web with the pinned local/CI SDK before docker compose build.
FROM nginx:1.27.4-alpine
COPY apps/client/deploy/nginx.conf /etc/nginx/conf.d/default.conf
COPY apps/client/build/web /usr/share/nginx/html
# A stale Flutter build cache can leave the bundle without fonts and crests: refuse to package it (fix: delete apps/client/.dart_tool/flutter_build, rebuild).
RUN cd /usr/share/nginx/html && test -s assets/FontManifest.json && test -s assets/AssetManifest.bin.json && test -s assets/fonts/MaterialIcons-Regular.otf && test -d assets/assets/teams
COPY apps/client/deploy/flutter_service_worker.js /usr/share/nginx/html/flutter_service_worker.js
EXPOSE 80
