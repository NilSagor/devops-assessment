const express = require("express");
const { version, env } = require("./config");
const logger = require("./logger");
const { client, httpRequestsTotal, httpErrorsTotal, httpRequestDuration } = require("./metrics");

const app = express();
let ready = true;

app.use((req, res, next) => {
  const end = httpRequestDuration.startTimer();
  res.on("finish", () => {
    const labels = { method: req.method, route: req.path, status: res.statusCode };
    httpRequestsTotal.inc(labels);
    if (res.statusCode >= 400) httpErrorsTotal.inc(labels);
    end(labels);
    logger.info({ method: req.method, path: req.path, status: res.statusCode }, "request");
  });
  next();
});

app.get("/", (_req, res) =>
  res.json({ message: "Hello from DevOps Task!", status: "running", version }));

app.get("/health", (_req, res) =>
  ready ? res.json({ status: "ok", env }) : res.status(503).json({ status: "not_ready" }));

app.get("/metrics", async (_req, res) => {
  res.set("Content-Type", client.register.contentType);
  res.send(await client.register.metrics());
});

module.exports = { app, setReady: (v) => { ready = v; } };
