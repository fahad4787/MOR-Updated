# Development image for the MOR web interface (Rails 7.2, Ruby 3.3)
FROM ruby:3.3-slim

RUN apt-get update -qq && apt-get install -y --no-install-recommends \
      build-essential pkg-config git default-libmysqlclient-dev libyaml-dev default-mysql-client \
      && rm -rf /var/lib/apt/lists/*

ENV BUNDLE_PATH=/bundle \
    BUNDLE_JOBS=8 \
    RAILS_ENV=development \
    TZ=UTC
# Setup -> Voices only opens when this folder exists (IVR is skipped, it stays empty).
RUN mkdir -p /home/mor/public/ivr_voices
WORKDIR /app
EXPOSE 3000
CMD ["bash", "-c", "rm -f tmp/pids/server.pid && bundle exec rails server -b 0.0.0.0 -p 3000"]
