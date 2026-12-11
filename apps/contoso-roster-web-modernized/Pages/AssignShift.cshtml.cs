using System.ComponentModel.DataAnnotations;
using System.Data;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.RazorPages;
using ContosoRostering.Web;

namespace ContosoRostering.Web.Pages;
public class AssignShiftModel(IRosterRepository repository, AssignmentService assignments) : PageModel
{
    [BindProperty, Required] public string Employee { get; set; } = "EMP-1019";
    [BindProperty, Required] public string Department { get; set; } = "";
    [BindProperty, Required, DataType(DataType.Date)] public DateTime? Date { get; set; }
    [BindProperty, Required] public string Shift { get; set; } = "M";
    [BindProperty] public bool Override { get; set; }
    public DataTable Departments { get; private set; } = null!;
    public AssignmentResult? Result { get; private set; }
    public string? Error { get; private set; }
    public void OnGet() { Departments = repository.GetDepartments(); Date = DateTime.Today.AddDays(1); }
    public async Task OnPostAsync()
    {
        Departments = repository.GetDepartments();
        if (!Departments.AsEnumerable().Any(r => Convert.ToString(r["Code"]) == Department)) ModelState.AddModelError(nameof(Department), "Select a valid department.");
        if (Shift is not ("M" or "E" or "N")) ModelState.AddModelError(nameof(Shift), "Select a valid shift.");
        if (!ModelState.IsValid) return;
        Employee = Employee.Trim().ToUpperInvariant();
        if (Employee.Length == 0) { ModelState.AddModelError(nameof(Employee), "Employee is required."); return; }
        try { Result = await assignments.Assign(Employee, Department, Date!.Value, Shift, Override); }
        catch (AssignmentDatabaseException ex) { Error = ex.Message; }
    }
}
