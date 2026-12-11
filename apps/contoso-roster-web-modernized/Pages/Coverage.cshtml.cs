using System.Data;
using Microsoft.AspNetCore.Mvc.RazorPages;
using ContosoRostering.Web;

namespace ContosoRostering.Web.Pages;
public class CoverageModel(IRosterRepository repository) : PageModel
{
    public DateTime Date { get; private set; }
    public DataTable Coverage { get; private set; } = null!;
    public int Under => Coverage.AsEnumerable().Count(r => Convert.ToString(r["CoverageStatus"]) != "OK");
    public void OnGet(DateTime? date) { Date = (date ?? DateTime.Today).Date; Coverage = repository.GetCoverage(Date); }
}
