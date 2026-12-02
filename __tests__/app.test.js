const { app } = require("../src/app");

let server;
let base;

beforeAll((done) => {
  server = app.listen(0, "127.0.0.1", () => {
    base = `http://127.0.0.1:${server.address().port}`;
    done();
  });
});

afterAll((done) => {
  server.close(done);
});

describe("endpoints", () => {
  test("GET / returns status payload", async () => {
    const res = await fetch(`${base}/`);
    expect(res.status).toBe(200);
    const body = await res.json();
    expect(body).toMatchObject({ status: "running" });
    expect(body.version).toBeDefined();
  });

  test("GET /health returns ok", async () => {
    const res = await fetch(`${base}/health`);
    expect(res.status).toBe(200);
    expect((await res.json()).status).toBe("ok");
  });

  test("GET /metrics exposes prometheus format", async () => {
    const res = await fetch(`${base}/metrics`);
    expect(res.status).toBe(200);
    const text = await res.text();
    expect(text).toContain("http_requests_total");
    expect(text).toContain("http_request_duration_seconds");
  });
});