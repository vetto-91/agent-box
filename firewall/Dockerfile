FROM ubuntu:26.04

LABEL agentbox.base="ubuntu26.04"

ENV DEBIAN_FRONTEND=noninteractive

RUN printf 'APT::Sandbox::User "root";\n' > /etc/apt/apt.conf.d/99docker-sandbox && \
    chmod 0644 /etc/apt/apt.conf.d/99docker-sandbox && \
    chmod 1777 /tmp

RUN apt-get update && apt-get upgrade -y --no-install-recommends && apt-get install -y --no-install-recommends \
    opensnitch \
    iptables \
    conntrack \
    iproute2 \
    ca-certificates \
    procps \
    jq \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /etc/opensnitchd/rules /run/opensnitch

COPY default-config.json /etc/opensnitchd/default-config.json
COPY system-fw.json /etc/opensnitchd/system-fw.json
COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh && \
    find / -xdev -perm /6000 -type f -exec chmod a-s {} + 2>/dev/null || true

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
