using Microsoft.AspNetCore.SignalR;

namespace HelloWeb.Hubs;

// Minimal SignalR hub for the device WebSocket gate. The probe negotiates a
// connection and invokes Echo over the JSON protocol.
public sealed class EchoHub : Hub
{
    public string Echo(string message) => message;

    public int Add(int left, int right) => left + right;

    public override async Task OnConnectedAsync()
    {
        await Clients.Caller.SendAsync("connected", Context.ConnectionId);
        await base.OnConnectedAsync();
    }
}
