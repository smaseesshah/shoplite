# Stage 1: Build environment
FROM maven:3.9-eclipse-temurin-21-alpine AS builder
WORKDIR /app
# Cache Maven dependencies
COPY pom.xml ./
RUN mvn dependency:go-offline
# Package the JAR
COPY src/ ./src/
RUN mvn clean package -DskipTests

# Stage 2: Minimal production environment
FROM eclipse-temurin:21-jre-alpine
# Create a restricted spring user and group
RUN addgroup -S spring && adduser -S spring -G spring
USER spring:spring
WORKDIR /app

# Pull only the compiled JAR from Stage 1
COPY --from=builder /app/target/*.jar app.jar

EXPOSE 8082
HEALTHCHECK --interval=30s --timeout=3s \
  CMD wget -qO- http://localhost:8082/health || exit 1

ENTRYPOINT ["java", "-jar", "app.jar"]