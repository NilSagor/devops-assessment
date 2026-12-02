const pino = require("pino");
const { logLevel, env } = require("./config");
module.exports = pino({ 
    level: logLevel, 
    base: { env }, 
    timestamp: pino.stdTimeFunctions.isoTime 
});