# SIPp (SIP test tool) for local call tests: a pretend provider and a test phone.
FROM ubuntu:24.04
RUN apt-get update -qq && apt-get install -y --no-install-recommends sip-tester \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /tmp
