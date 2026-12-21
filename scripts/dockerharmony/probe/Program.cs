using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;

var current = CultureInfo.CurrentCulture;
var sv = new CultureInfo("sv-SE");
var de = new CultureInfo("de-DE");
var fr = new CultureInfo("fr-FR");
var count = CultureInfo.GetCultures(CultureTypes.AllCultures).Length;
var invariant = ReferenceEquals(current, CultureInfo.InvariantCulture);
var svCmp = sv.CompareInfo.Compare("ä", "z", CompareOptions.None);
var deNum = 1234.5.ToString("N2", de);
var deCur = 1234.5.ToString("C", de);
var frDate = new DateTime(2026, 12, 17, 13, 5, 0).ToString("D", fr);
var trOk = "i".ToUpper(new CultureInfo("tr-TR")) == "\u0130";
var decomposed = "\u00e9".Normalize(NormalizationForm.FormD);
var normOk = decomposed.Length == 2 && decomposed[0] == 'e' && decomposed[1] == '\u0301';
var idn = new IdnMapping().GetAscii("münchen.example");
Console.WriteLine(
    $"GLOBPROBE current={current.Name} invariant={invariant} cultures={count} " +
    $"svCmp={svCmp} num={deNum} curEur={deCur.Contains('\u20ac')} dateOk={frDate.Contains("2026") && frDate.Length > 10} " +
    $"tr={trOk} norm={normOk} idn={idn} icu_data={Environment.GetEnvironmentVariable("ICU_DATA")}");
var tzdir = Environment.GetEnvironmentVariable("TZDIR") ?? "(unset)";
try
{
    var berlin = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");
    var summer = new DateTime(2026, 7, 1, 12, 0, 0, DateTimeKind.Utc);
    var zones = TimeZoneInfo.GetSystemTimeZones().Count;
    Console.WriteLine(
        $"TZPROBE tzdir={tzdir} tzid={berlin.Id} tzoffset={berlin.GetUtcOffset(summer)} " +
        $"tzdst={berlin.IsDaylightSavingTime(summer)} tzzones={zones}");
}
catch (Exception ex)
{
    Console.WriteLine($"TZPROBE tzdir={tzdir} exception={ex.GetType().Name}: {ex.Message}");
    return 1;
}
return 0;
