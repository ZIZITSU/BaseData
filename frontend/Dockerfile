# Development image for the web app. docker-compose mounts ./frontend at /app
# and runs `npm run dev`; node_modules stays inside the container.
FROM node:22-slim

WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY . .
# The container runs as the developer's user ID (docker-compose.yml), so the
# build folder, mounted as a volume, must be writable by any user.
RUN mkdir -p .next-docker && chmod 1777 .next-docker

EXPOSE 3000
CMD ["npm", "run", "dev", "--", "--hostname", "0.0.0.0"]
