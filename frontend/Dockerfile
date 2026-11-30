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

# Grant the built-in 'nginx' user ownership of required directories 
RUN chown -R nginx:nginx /var/cache/nginx /var/run /var/log/nginx /etc/nginx/conf.d

# Switch to the non-root 'nginx' user for security compliance
USER nginx

# Expose port 80 as required by the architecture
EXPOSE 80

# Health check to ensure the React app is being served
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://localhost/ || exit 1

# Use exec-form CMD to start Nginx
CMD ["nginx", "-g", "daemon off;"]