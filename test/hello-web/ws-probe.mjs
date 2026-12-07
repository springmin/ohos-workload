// Minimal WebSocket probe used by run-device.sh. Node 22+ has a global
// WebSocket; the OpenHarmony test host uses Node 26.
const url = process.argv[2] ?? "ws://127.0.0.1:5080/ws";
const timeout = setTimeout(() => {
  console.error("ws probe: timeout");
  process.exit(1);
}, 10000);

const socket = new WebSocket(url);
socket.onopen = () => socket.send("ping");
socket.onmessage = (event) => {
  clearTimeout(timeout);
  const text = String(event.data);
  console.log(text);
  socket.close();
  process.exit(text === "ping" ? 0 : 1);
};
socket.onerror = (event) => {
  clearTimeout(timeout);
  console.error("ws probe: error", event?.message ?? event);
  process.exit(1);
};
