module.exports = {
  port: parseInt(process.env.PORT || "8080", 10),
  logLevel: process.env.LOG_LEVEL || "info",
  env: process.env.APP_ENV || "development",
  version: process.env.APP_VERSION || "1.0.0",
};