using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;

namespace IcuProbe;

internal static class Program
{
    private static int Main()
    {
        try
        {
            var current = CultureInfo.CurrentCulture;
            var sv = new CultureInfo("sv-SE");
            var de = new CultureInfo("de-DE");
            var fr = new CultureInfo("fr-FR");
            var count = CultureInfo.GetCultures(CultureTypes.AllCultures).Length;
            var svCmp = sv.CompareInfo.Compare("ä", "z", CompareOptions.None);
            var deNum = 1234.5.ToString("N2", de);
            var deCur = 1234.5.ToString("C", de);
            var frDate = new DateTime(2026, 12, 17, 13, 5, 0).ToString("D", fr);
            var trOk = "i".ToUpper(new CultureInfo("tr-TR")) == "\u0130";
            var decomposed = "\u00e9".Normalize(NormalizationForm.FormD);
            var normOk = decomposed.Length == 2 && decomposed[0] == 'e' && decomposed[1] == '\u0301';
            var idn = new IdnMapping().GetAscii("münchen.example");
            Frank.Info(
                $"GLOBPROBE current={current.Name} invariant={current.Name.Length == 0} cultures={count} " +
                $"svCmp={svCmp} num={deNum} curEur={deCur.Contains('\u20ac')} dateOk={frDate.Contains("2026") && frDate.Length > 10} " +
                $"tr={trOk} norm={normOk} idn={idn} icu_data={Environment.GetEnvironmentVariable("ICU_DATA")}");
        }
        catch (Exception ex)
        {
            Frank.Info("GLOBPROBE exception " + ex);
        }

        Thread.Sleep(3000);
        return 0;
    }
}

public static class Frank
{
    [DllImport("libhilog_ndk.z.so", EntryPoint = "OH_LOG_PrintMsg")]
    private static extern int OH_LOG_PrintMsg(int type, int level, uint domain, string tag, string message);

    public static void Info(string message)
    {
        try { _ = OH_LOG_PrintMsg(0, 4, 0x0000, "icuprobe", message); } catch { }
    }
}
