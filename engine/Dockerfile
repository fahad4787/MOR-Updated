# mor-engine: small static Go program in a minimal image.
FROM golang:1.23-alpine AS build
WORKDIR /src
COPY go.mod go.sum* ./
RUN go mod download
COPY *.go ./
RUN go mod tidy && CGO_ENABLED=0 go build -trimpath -ldflags="-s -w" -o /mor-engine .

FROM alpine:3.20
RUN apk add --no-cache tzdata nftables && adduser -D -H engine \
 && mkdir -p /etc/asterisk/generated && chown engine /etc/asterisk/generated
ENV TZ=UTC
COPY --from=build /mor-engine /usr/local/bin/mor-engine
USER engine
EXPOSE 4573
ENTRYPOINT ["/usr/local/bin/mor-engine"]
CMD ["serve"]
