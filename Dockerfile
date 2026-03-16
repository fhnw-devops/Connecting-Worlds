# ----------------------- STAGE 1: DEPENDENCY CACHE ----------------------------
# Erste Stage: Lädt nur Maven-Dependencies herunter für optimales Caching
FROM quay.io/quarkus/ubi-quarkus-mandrel-builder-image:jdk-21 AS deps

WORKDIR /build

# Wechselt zu non-root User für Security
USER quarkus

# Kopiert nur Build-Dateien (keine Source) für Docker-Layer-Caching
# Bei Änderungen an src/ werden diese Layer wiederverwendet
COPY --chown=quarkus:quarkus mvnw* .
COPY --chown=quarkus:quarkus .mvn .mvn
COPY --chown=quarkus:quarkus pom.xml .

# Lädt alle Maven-Dependencies herunter und cached sie
# -B = Batch-Mode (kein interaktiver Output)
RUN ./mvnw dependency:go-offline -B

# ------------------------ STAGE 2: BUILDER -------------------------------------
# Zweite Stage: Kompiliert die Anwendung zu einem Native Binary
FROM quay.io/quarkus/ubi-quarkus-mandrel-builder-image:jdk-21 AS builder

WORKDIR /build

USER quarkus

# Kopiert cached Dependencies aus Stage 1 (spart viel Zeit!)
COPY --from=deps --chown=quarkus:quarkus /home/quarkus/.m2 /home/quarkus/.m2

# Kopiert Build-Files und kompletten Source-Code
COPY --chown=quarkus:quarkus mvnw* .
COPY --chown=quarkus:quarkus .mvn .mvn
COPY --chown=quarkus:quarkus pom.xml .
COPY --chown=quarkus:quarkus checkstyle.xml .
COPY --chown=quarkus:quarkus src ./src

# Native Compilation mit GraalVM/Mandrel
# -Dnative = Erstellt Native Binary (statt JAR)
# -B = Batch-Mode
# API-Key wird als Build-Argument übergeben
RUN ./mvnw package -Dnative -DskipTests -B

# ------------------------ STAGE 3: MINIMAL RUNTIME -----------------------------
# Finale Stage: Minimales Runtime-Image (nur ~20MB)
FROM alpine:3.19 AS runtime

# Installiert notwendige Runtime-Libraries für Native Binary
# gcompat = GNU libc Kompatibilität für Alpine (musl-based)
# libstdc++ = C++ Standard-Library
# Erstellt non-root User mit fester UID 1001
RUN apk add --no-cache gcompat libstdc++ && adduser -D -u 1001 quarkus

WORKDIR /work/

# Setzt Permissions für non-root User und Gruppe
# g+rwX = Gruppe erhält read/write/execute
RUN chown 1001 /work \
    && chmod "g+rwX" /work \
    && chown 1001:root /work

# Kopiert kompiliertes Native Binary aus Builder-Stage
# --chmod=0755 = Executable für Owner, read+execute für alle
COPY --from=builder --chown=1001:root --chmod=0755 /build/target/*-runner /work/application

# Exponiert Port 8080 für HTTP-Traffic
EXPOSE 8080

# Wechselt zu non-root User (Security Best Practice)
USER 1001

# Startet die Native Application
# -Dquarkus.http.host=0.0.0.0 = Bindet auf alle Interfaces
ENTRYPOINT ["./application", "-Dquarkus.http.host=0.0.0.0"]