FROM oven/bun:1.3
WORKDIR /app
COPY package.json bun.lock ./
RUN bun install --production --frozen-lockfile
COPY src ./src
COPY site ./site
ENV PORT=8080 NODE_ENV=production
EXPOSE 8080
CMD ["bun", "src/server.ts"]
