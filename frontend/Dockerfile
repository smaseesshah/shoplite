# Stage 1: Build the React application
FROM node:26-alpine AS builder
WORKDIR /app

# Cache dependencies
COPY package.json package-lock.json ./
RUN npm ci

# Copy the rest of the frontend code and build it
COPY . .
RUN npm run build

# Stage 2: Minimal Nginx production server
FROM nginx:1.27-alpine

# Copy the Vite build output (from /app/dist) to Nginx's web directory
COPY --from=builder /app/dist /usr/share/nginx/html

# Copy the Nginx config to the templates directory
COPY nginx.conf /etc/nginx/templates/default.conf.template

# Remove the root-only user directive, move the pid file to a writable path,
# and grant the nginx user ownership of runtime directories.
RUN sed -i '/^user /d' /etc/nginx/nginx.conf \
    && sed -i 's|/var/run/nginx.pid|/tmp/nginx.pid|' /etc/nginx/nginx.conf \
    && chown -R nginx:nginx /var/cache/nginx /var/log/nginx /etc/nginx/conf.d

# Switch to the non-root 'nginx' user for security compliance
USER nginx

# Expose port 80 as required by the architecture
EXPOSE 80

# Health check to ensure the React app is being served
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD wget -qO- http://127.0.0.1/health || exit 1

# Use exec-form CMD to start Nginx
CMD ["nginx", "-g", "daemon off;"]