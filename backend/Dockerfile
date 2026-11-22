FROM node:24-alpine
WORKDIR /app
RUN corepack enable
COPY package.json pnpm-lock.yaml ./
RUN pnpm install --frozen-lockfile --prod
COPY src ./src
COPY migrations ./migrations
COPY fixtures ./fixtures
ENV NODE_ENV=production
USER node
EXPOSE 3000
CMD ["node", "src/main.ts"]
