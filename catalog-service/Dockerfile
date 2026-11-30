# Use a pinned Alpine base image (never 'latest')
FROM node:26-alpine

# Set the working directory inside the container
WORKDIR /app

# Copy dependency files first to cache the npm install layer
COPY package.json package-lock.json ./

# Install only production dependencies
RUN npm ci --omit=dev

# Copy the rest of the application source code
COPY src/ ./src/

# Switch to the built-in non-root 'node' user for security
USER node

# Expose the port defined in the project specs
EXPOSE 3000

# Add the required health check using the /health endpoint
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://localhost:3000/health || exit 1

# Use exec-form CMD to start the application
CMD ["node", "src/index.js"]