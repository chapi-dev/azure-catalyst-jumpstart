using System.Data;
using Microsoft.AspNetCore.Mvc.RazorPages;
using ContosoRostering.Web;

namespace ContosoRostering.Web.Pages;
public class StaffModel(IRosterRepository repository, ITimeClockClient clock) : PageModel
{
    public string Employee { get; private set; } = "";
    public DataSet Profile { get; private set; } = null!;
    public Attendance? Attendance { get; private set; }
    public async Task OnGetAsync(string? emp)
    {
        Employee = (string.IsNullOrEmpty(emp) ? "EMP-1019" : emp).ToUpperInvariant();
        Profile = repository.GetStaffProfile(Employee);
        if (Profile.Tables[0].Rows.Count != 0) Attendance = await clock.GetAttendance(Employee);
    }
}
