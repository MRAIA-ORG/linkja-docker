FROM adoptopenjdk/openjdk11:alpine
LABEL maintainer="luke.rasmussen@gmail.com"

ARG BUILD_DATE
ARG VERSION
ARG LINKJA_UID=10001
ARG LINKJA_GID=10001

LABEL org.opencontainers.image.title="linkja-matching"
LABEL org.opencontainers.image.description="Linkja process used to perform matching across patient identifier hashes"
LABEL org.opencontainers.image.authors="Luke Rasmussen"
LABEL org.opencontainers.image.source="https://github.com/linkja/linkja-matching"
LABEL org.opencontainers.image.url="https://linkja.github.io/"
LABEL org.opencontainers.image.version=$VERSION
LABEL org.opencontainers.image.build-date=$BUILD_DATE

RUN apk update && apk upgrade && \
    apk add --no-cache \
        git \
        maven \
        dos2unix && \
    mkdir /opt/linkja && \
    mkdir /data

WORKDIR /opt/linkja
RUN git clone https://github.com/linkja/linkja-matching.git
WORKDIR /opt/linkja/linkja-matching
RUN mvn clean package && \
    cp ./target/Matching-*-jar-with-dependencies.jar /opt/linkja/linkja-matching.jar
WORKDIR /opt/linkja

COPY linkja-matching.sh .
RUN dos2unix linkja-matching.sh
RUN ["chmod", "0755", "/opt/linkja/linkja-matching.sh"]

# Clean up the items we no longer need
RUN rm -rf /opt/linkja/linkja-matching/ && \
    rm -rf /opt/linkja/.m2 && \
    apk del dos2unix git maven

RUN addgroup -g "${LINKJA_GID}" linkja \
 && adduser -D -H -u "${LINKJA_UID}" -G linkja -h /opt/linkja -s /sbin/nologin linkja \
 && chmod -R a+rX /opt/linkja \
 && chown linkja:linkja /data

USER linkja

ENTRYPOINT [ "./linkja-matching.sh" ]
