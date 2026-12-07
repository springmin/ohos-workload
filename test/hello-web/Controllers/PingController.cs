using Microsoft.AspNetCore.Mvc;

namespace HelloWeb.Controllers;

[ApiController]
[Route("api/[controller]")]
public sealed class PingController : ControllerBase
{
    [HttpGet]
    public string Get() => "pong";
}
