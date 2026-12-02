const { app } = require('./app');
const { port } = require("./config");
const logger = require("./logger");

const server = app.listen(port, () => logger.info({ port }, "server_started"));

function shutdown(signal) {
  logger.info({ signal }, "shutdown_initiated");
  server.close((err) => {
    if (err) { logger.error(err, "shutdown_error"); process.exit(1); }
    logger.info("shutdown_complete"); process.exit(0);
  });
  setTimeout(() => { logger.error("forced_shutdown"); process.exit(1); }, 10000).unref();
}
process.on("SIGTERM", () => shutdown("SIGTERM"));
process.on("SIGINT", () => shutdown("SIGINT"));