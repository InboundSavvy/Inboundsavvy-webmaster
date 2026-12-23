# The tests in a container, for a runner that gives them no Docker socket.
# Quartermaster runs them this way:
#   qm-container --file tests/Dockerfile -- bash tests/run.sh
# "bash" is a current one here, and /usr/local/bin/bash is the 3.2 that the
# suite runs every test under as well.
FROM bash:3.2
RUN apk add --no-cache bash git python3
ENV PATH=/bin:/usr/bin:/sbin:/usr/sbin:/usr/local/bin
WORKDIR /suite
COPY . .
