-- ContosoRoster programmability. Includes cross-database references (Azure SQL Database
-- blocker, fine on SQL MI), PIVOT, RAISERROR, scalar UDFs and concatenated dynamic SQL.
USE ContosoRoster;
GO
CREATE OR ALTER FUNCTION dbo.fn_StaffHoursInWeek (@StaffId INT, @WeekStart DATE)
RETURNS DECIMAL(6,1)
AS
BEGIN
    DECLARE @h DECIMAL(6,1);
    SELECT @h = ISNULL(SUM(t.Hours), 0)
    FROM dbo.ShiftAssignments a JOIN dbo.ShiftTypes t ON t.ShiftCode = a.ShiftCode
    WHERE a.StaffId = @StaffId AND a.ShiftDate >= @WeekStart AND a.ShiftDate < DATEADD(DAY, 7, @WeekStart);
    RETURN @h;
END
GO
CREATE OR ALTER TRIGGER dbo.trg_ShiftAssignments_Audit ON dbo.ShiftAssignments
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    INSERT dbo.AuditLog (TableName, Action, KeyValue)
    SELECT 'ShiftAssignments', CASE WHEN d.AssignmentId IS NULL THEN 'I' WHEN i.AssignmentId IS NULL THEN 'D' ELSE 'U' END,
           CAST(COALESCE(i.AssignmentId, d.AssignmentId) AS VARCHAR(50))
    FROM inserted i FULL OUTER JOIN deleted d ON i.AssignmentId = d.AssignmentId;
END
GO
CREATE OR ALTER VIEW dbo.vw_RosterDetail
AS
SELECT a.AssignmentId, a.ShiftDate, a.ShiftCode, t.Name AS ShiftName, t.StartTime, t.EndTime, t.Hours, a.Status,
       s.StaffId, s.EmployeeNo, s.FirstName + N' ' + s.LastName AS FullName, s.Role,
       d.DepartmentId, d.Code AS DepartmentCode, d.Name AS DepartmentName
FROM dbo.ShiftAssignments a
JOIN dbo.Staff s ON s.StaffId = a.StaffId
JOIN dbo.Departments d ON d.DepartmentId = a.DepartmentId
JOIN dbo.ShiftTypes t ON t.ShiftCode = a.ShiftCode;
GO
CREATE OR ALTER VIEW dbo.vw_AllAssignmentsWithArchive
AS
SELECT AssignmentId, StaffId, DepartmentId, ShiftDate, ShiftCode, Status, CAST(0 AS BIT) AS IsArchived FROM dbo.ShiftAssignments
UNION ALL
SELECT AssignmentId, StaffId, DepartmentId, ShiftDate, ShiftCode, Status, CAST(1 AS BIT) FROM ContosoRosterArchive.dbo.ArchivedAssignments;
GO
-- Weekly roster grid for one department: one row per employee, one column per day.
CREATE OR ALTER PROCEDURE dbo.usp_GetWeeklyRoster @DepartmentCode VARCHAR(5), @WeekStart DATE
AS
BEGIN
    SET NOCOUNT ON;
    SELECT EmployeeNo, FullName, Role, [1] AS D1, [2] AS D2, [3] AS D3, [4] AS D4, [5] AS D5, [6] AS D6, [7] AS D7,
           dbo.fn_StaffHoursInWeek(StaffId, @WeekStart) AS WeekHours
    FROM (
        SELECT s.StaffId, s.EmployeeNo, s.FirstName + N' ' + s.LastName AS FullName, s.Role,
               DATEDIFF(DAY, @WeekStart, a.ShiftDate) + 1 AS DayIndex, a.ShiftCode
        FROM dbo.Staff s
        JOIN dbo.Departments d ON d.DepartmentId = s.DepartmentId AND d.Code = @DepartmentCode
        LEFT JOIN dbo.ShiftAssignments a ON a.StaffId = s.StaffId
             AND a.ShiftDate >= @WeekStart AND a.ShiftDate < DATEADD(DAY, 7, @WeekStart)
        WHERE s.IsActive = 1
    ) src
    PIVOT (MAX(ShiftCode) FOR DayIndex IN ([1], [2], [3], [4], [5], [6], [7])) p
    ORDER BY CASE Role WHEN 'DOCTOR' THEN 0 WHEN 'NURSE' THEN 1 ELSE 2 END, FullName;
END
GO
-- Staffing coverage per department and shift against the minimums.
CREATE OR ALTER PROCEDURE dbo.usp_GetCoverage @Date DATE
AS
BEGIN
    SET NOCOUNT ON;
    SELECT d.Code, d.Name AS DepartmentName, t.ShiftCode, t.Name AS ShiftName,
           SUM(CASE WHEN s.Role = 'NURSE'  THEN 1 ELSE 0 END) AS Nurses,  d.MinNurses,
           SUM(CASE WHEN s.Role = 'DOCTOR' THEN 1 ELSE 0 END) AS Doctors, d.MinDoctors,
           SUM(CASE WHEN s.Role = 'NA'     THEN 1 ELSE 0 END) AS Assistants, d.MinAssistants,
           CASE WHEN SUM(CASE WHEN s.Role = 'NURSE' THEN 1 ELSE 0 END) < d.MinNurses
                  OR SUM(CASE WHEN s.Role = 'DOCTOR' THEN 1 ELSE 0 END) < d.MinDoctors
                  OR SUM(CASE WHEN s.Role = 'NA' THEN 1 ELSE 0 END) < d.MinAssistants
                THEN 'UNDERSTAFFED' ELSE 'OK' END AS CoverageStatus
    FROM dbo.Departments d
    CROSS JOIN dbo.ShiftTypes t
    LEFT JOIN dbo.ShiftAssignments a ON a.DepartmentId = d.DepartmentId AND a.ShiftCode = t.ShiftCode AND a.ShiftDate = @Date
    LEFT JOIN dbo.Staff s ON s.StaffId = a.StaffId
    GROUP BY d.Code, d.Name, d.SortOrder, t.ShiftCode, t.Name, t.StartTime, d.MinNurses, d.MinDoctors, d.MinAssistants
    ORDER BY d.SortOrder, t.StartTime;
END
GO
CREATE OR ALTER PROCEDURE dbo.usp_GetStaffProfile @EmployeeNo VARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    SELECT s.StaffId, s.EmployeeNo, s.FirstName, s.LastName, s.Role, s.Email, s.Phone, s.HireDate,
           d.Code AS DepartmentCode, d.Name AS DepartmentName
    FROM dbo.Staff s JOIN dbo.Departments d ON d.DepartmentId = s.DepartmentId
    WHERE s.EmployeeNo = @EmployeeNo;
    SELECT ShiftDate, ShiftCode, ShiftName, StartTime, EndTime, DepartmentName, Status
    FROM dbo.vw_RosterDetail
    WHERE EmployeeNo = @EmployeeNo AND ShiftDate BETWEEN DATEADD(DAY, -7, CAST(GETDATE() AS DATE)) AND DATEADD(DAY, 14, CAST(GETDATE() AS DATE))
    ORDER BY ShiftDate, StartTime;
    SELECT FromDate, ToDate, LeaveType, Status FROM dbo.LeaveRequests l JOIN dbo.Staff s ON s.StaffId = l.StaffId
    WHERE s.EmployeeNo = @EmployeeNo AND l.ToDate >= CAST(GETDATE() AS DATE);
END
GO
CREATE OR ALTER PROCEDURE dbo.usp_AssignShift
    @EmployeeNo VARCHAR(10), @DepartmentCode VARCHAR(5), @ShiftDate DATE, @ShiftCode CHAR(1), @AssignmentId INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @StaffId INT, @DepartmentId INT;
    SELECT @StaffId = StaffId FROM dbo.Staff WHERE EmployeeNo = @EmployeeNo AND IsActive = 1;
    SELECT @DepartmentId = DepartmentId FROM dbo.Departments WHERE Code = @DepartmentCode;
    IF @StaffId IS NULL OR @DepartmentId IS NULL
    BEGIN
        RAISERROR('Unknown employee or department (%s / %s)', 16, 1, @EmployeeNo, @DepartmentCode);
        RETURN;
    END
    IF EXISTS (SELECT 1 FROM dbo.LeaveRequests WHERE StaffId = @StaffId AND Status = 'APPROVED' AND @ShiftDate BETWEEN FromDate AND ToDate)
    BEGIN
        RAISERROR('%s has approved leave on that date', 16, 1, @EmployeeNo);
        RETURN;
    END
    IF EXISTS (SELECT 1 FROM dbo.ShiftAssignments WHERE StaffId = @StaffId AND ShiftDate = @ShiftDate)
    BEGIN
        RAISERROR('%s already has a shift on that date', 16, 1, @EmployeeNo);
        RETURN;
    END
    INSERT dbo.ShiftAssignments (StaffId, DepartmentId, ShiftDate, ShiftCode, Status, Comments)
    VALUES (@StaffId, @DepartmentId, @ShiftDate, @ShiftCode, 'PLANNED', N'Assigned from the rostering app');
    SET @AssignmentId = SCOPE_IDENTITY();
END
GO
-- Moves old roster rows into the archive database (cross-database, dynamic SQL).
CREATE OR ALTER PROCEDURE dbo.usp_ArchiveOldRoster @Days INT = 42
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @sql NVARCHAR(MAX) = N'
        INSERT ContosoRosterArchive.dbo.ArchivedAssignments (AssignmentId, StaffId, DepartmentId, ShiftDate, ShiftCode, Status)
        SELECT AssignmentId, StaffId, DepartmentId, ShiftDate, ShiftCode, Status FROM dbo.ShiftAssignments
        WHERE ShiftDate < DATEADD(DAY, -' + CAST(@Days AS NVARCHAR(10)) + N', CAST(GETDATE() AS DATE))
          AND AssignmentId NOT IN (SELECT AssignmentId FROM ContosoRosterArchive.dbo.ArchivedAssignments);
        DELETE a FROM dbo.ShiftAssignments a
        WHERE a.ShiftDate < DATEADD(DAY, -' + CAST(@Days AS NVARCHAR(10)) + N', CAST(GETDATE() AS DATE))
          AND NOT EXISTS (SELECT 1 FROM dbo.ShiftSwapRequests w WHERE w.AssignmentId = a.AssignmentId);';
    EXEC (@sql);
END
GO
CREATE OR ALTER PROCEDURE dbo.usp_SearchStaff @Term NVARCHAR(50)
AS
BEGIN
    -- Legacy dynamic SQL built by concatenation (SQL injection risk the security review should flag).
    DECLARE @sql NVARCHAR(MAX) = N'SELECT EmployeeNo, FirstName, LastName, Role FROM dbo.Staff WHERE LastName LIKE ''%' + @Term + N'%''';
    EXEC (@sql);
END
GO
