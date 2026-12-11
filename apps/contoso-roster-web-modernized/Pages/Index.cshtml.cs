using System.Data;
using Microsoft.AspNetCore.Mvc.RazorPages;
using ContosoRostering.Web;

namespace ContosoRostering.Web.Pages;

public class IndexModel(IRosterRepository repository) : PageModel
{
    public DateTime Week { get; private set; }
    public string Department { get; private set; } = "ED";
    public DataTable Departments { get; private set; } = null!;
    public DataTable Roster { get; private set; } = null!;
    public DataRow Stats { get; private set; } = null!;
    public void OnGet(string? dept, DateTime? week)
    {
        Week = RosterRepository.MondayOf(week ?? DateTime.Today);
        Department = string.IsNullOrEmpty(dept) ? "ED" : dept;
        Departments = repository.GetDepartments();
        Roster = repository.GetWeeklyRoster(Department, Week);
        Stats = repository.GetStats().Rows[0];
    }
}
