using Microsoft.AspNetCore.Mvc;

namespace HelloWeb.Controllers;

// Attribute-routed MVC controller that renders a Razor view. This is the
// device proof for the Razor view engine (the /api/ping controller only
// exercises content negotiation).
[Route("razor")]
public sealed class HomeController : Controller
{
    [HttpGet]
    public IActionResult Index() => View();
}
