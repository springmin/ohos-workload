// Minimal SignalR JSON-protocol probe used by run-device.sh. It negotiates a
// connection, opens the WebSocket, performs the handshake, and invokes Echo.
const baseUrl = process.argv[2] ?? "http://127.0.0.1:5080";
const recordSeparator = "\u001e";

const timeout = setTimeout(() => {
  console.error("signalr probe: timeout");
  process.exit(1);
}, 15000);

function fail(message) {
  clearTimeout(timeout);
  console.error("signalr probe: " + message);
  process.exit(1);
}

async function main() {
  const negotiate = await fetch(`${baseUrl}/hub/negotiate?negotiateVersion=1`, {
    method: "POST",
  });
  if (!negotiate.ok) {
    fail(`negotiate HTTP ${negotiate.status}`);
  }
  const body = await negotiate.json();
  if (!body.connectionToken) {
    fail("negotiate response has no connectionToken");
  }

  const wsUrl = baseUrl.replace(/^http/, "ws") +
    `/hub?id=${encodeURIComponent(body.connectionToken)}`;
  const socket = new WebSocket(wsUrl);
  let handshook = false;

  socket.onopen = () => {
    socket.send(JSON.stringify({ protocol: "json", version: 1 }) + recordSeparator);
  };

  socket.onmessage = (event) => {
    for (const frame of String(event.data).split(recordSeparator)) {
      if (!frame) {
        continue;
      }
      const message = JSON.parse(frame);
      if (!handshook) {
        handshook = true;
        socket.send(JSON.stringify({
          type: 1,
          invocationId: "1",
          target: "Echo",
          arguments: ["signalr-ping"],
        }) + recordSeparator);
        continue;
      }
      if (message.type === 3 && message.invocationId === "1") {
        if (message.error) {
          fail(`invocation error: ${message.error}`);
        }
        clearTimeout(timeout);
        console.log("signalr echo:", message.result);
        socket.close();
        process.exit(message.result === "signalr-ping" ? 0 : 1);
      }
    }
  };

  socket.onerror = () => fail("websocket error");
}

main().catch((error) => fail(String(error)));
