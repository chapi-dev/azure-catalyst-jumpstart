-- Seed data for ContosoRoster (Contoso General Hospital).
-- Staff EMP-1001..EMP-1120 and their 8-day rotation (M M E E N N - -) are generated with the
-- SAME deterministic formulas as the Oracle TIMECLOCK seed, so roster and clock data match.
USE ContosoRoster;
GO
SET NOCOUNT ON;
IF NOT EXISTS (SELECT 1 FROM dbo.Departments)
BEGIN
    INSERT dbo.Departments (Code, Name, Floor, MinNurses, MinDoctors, MinAssistants, SortOrder) VALUES
    ('ED',  N'Emergency Department', N'Ground floor', 3, 1, 1, 0),
    ('ICU', N'Intensive Care Unit',  N'Floor 2',      3, 1, 1, 1),
    ('PED', N'Pediatrics',           N'Floor 3',      2, 1, 1, 2),
    ('SUR', N'Surgical Block',       N'Floor 1',      2, 1, 1, 3),
    ('IMD', N'Internal Medicine',    N'Floor 4',      2, 1, 1, 4),
    ('MAT', N'Maternity',            N'Floor 5',      2, 1, 1, 5);
    INSERT dbo.ShiftTypes (ShiftCode, Name, StartTime, EndTime, Hours, Color) VALUES
    ('M', N'Morning', '07:00', '15:00', 8.0,  '#ffe08a'),
    ('E', N'Evening', '15:00', '23:00', 8.0,  '#9ad0f5'),
    ('N', N'Night',   '23:00', '07:00', 8.0,  '#b9a6e8');
END
GO
IF NOT EXISTS (SELECT 1 FROM dbo.Staff)
BEGIN
    DECLARE @first TABLE (i INT PRIMARY KEY, n NVARCHAR(40));
    DECLARE @last  TABLE (i INT PRIMARY KEY, n NVARCHAR(60));
    INSERT @first VALUES (0,N'Emma'),(1,N'Liam'),(2,N'Sofia'),(3,N'Noah'),(4,N'Olivia'),(5,N'Lucas'),(6,N'Mia'),
        (7,N'Ethan'),(8,N'Amara'),(9,N'Mateo'),(10,N'Chloe'),(11,N'Arjun'),(12,N'Hana'),(13,N'David'),(14,N'Elena'),
        (15,N'Kenji'),(16,N'Laura'),(17,N'Omar'),(18,N'Ana'),(19,N'Samuel');
    INSERT @last VALUES (0,N'Garcia'),(1,N'Smith'),(2,N'Nguyen'),(3,N'Rossi'),(4,N'Kowalski'),(5,N'Martin'),
        (6,N'Silva'),(7,N'Johnson'),(8,N'Kim'),(9,N'Novak'),(10,N'Haddad'),(11,N'Okafor'),(12,N'Andersen'),(13,N'Patel'),
        (14,N'Dubois'),(15,N'Tanaka'),(16,N'Schmidt'),(17,N'Moreno'),(18,N'Larsen'),(19,N'Costa');
    ;WITH n AS (SELECT TOP (120) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) AS i FROM sys.all_objects)
    INSERT dbo.Staff (EmployeeNo, FirstName, LastName, Role, DepartmentId, RotationSeq, Email, Phone, HireDate, Notes)
    SELECT 'EMP-' + CAST(1000 + n.i AS VARCHAR(10)), f.n, l.n,
           CASE n.i % 5 WHEN 0 THEN 'DOCTOR' WHEN 1 THEN 'NA' ELSE 'NURSE' END,
           d.DepartmentId, n.i,
           'emp' + CAST(1000 + n.i AS VARCHAR(10)) + '@contosohealth.example',
           '+1 555 ' + RIGHT('0000' + CAST(n.i * 7919 % 10000 AS VARCHAR(4)), 4),
           DATEADD(DAY, -((n.i * 37) % 6000), '2026-01-01'),
           'Record migrated from the 2011 HR system.'
    FROM n
    JOIN @first f ON f.i = (n.i - 1) % 20
    JOIN @last  l ON l.i = ((n.i - 1) / 20 + n.i * 7) % 20
    JOIN dbo.Departments d ON d.SortOrder = (n.i - 1) % 6;
END
GO
IF NOT EXISTS (SELECT 1 FROM dbo.ShiftAssignments)
BEGIN
    DECLARE @epoch DATE = '2026-01-05';
    DECLARE @today DATE = CAST(GETDATE() AS DATE);
    DECLARE @from DATE = DATEADD(DAY, -56, @today), @to DATE = DATEADD(DAY, 28, @today);

    -- Planned / worked shifts from the rotation pattern.
    ;WITH days AS (
        SELECT TOP (DATEDIFF(DAY, @from, @to) + 1) DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, @from) AS d
        FROM sys.all_objects),
    rot AS (
        SELECT s.StaffId, s.DepartmentId, s.RotationSeq, days.d,
               SUBSTRING('MMEENN--', ((DATEDIFF(DAY, @epoch, days.d) + s.RotationSeq) % 8 + 8) % 8 + 1, 1) AS Code
        FROM dbo.Staff s CROSS JOIN days)
    INSERT dbo.ShiftAssignments (StaffId, DepartmentId, ShiftDate, ShiftCode, Status)
    SELECT StaffId, DepartmentId, d, Code, CASE WHEN d < @today THEN 'WORKED' ELSE 'PLANNED' END
    FROM rot WHERE Code <> '-';

    -- Urgent cover: some staff picked up an evening shift right after their second night
    -- (less than 11h rest). The Oracle time & attendance system flags these.
    ;WITH days AS (
        SELECT TOP (56) DATEADD(DAY, ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1, @from) AS d FROM sys.all_objects)
    INSERT dbo.ShiftAssignments (StaffId, DepartmentId, ShiftDate, ShiftCode, Status, Comments)
    SELECT s.StaffId, s.DepartmentId, days.d, 'E', 'WORKED', N'Urgent cover'
    FROM dbo.Staff s CROSS JOIN days
    WHERE s.RotationSeq % 19 = 0
      AND ((DATEDIFF(DAY, @epoch, days.d) + s.RotationSeq) % 8 + 8) % 8 = 6;

    -- Approved leave next week creates understaffed shifts in the coverage view.
    INSERT dbo.LeaveRequests (StaffId, FromDate, ToDate, LeaveType)
    SELECT StaffId, DATEADD(DAY, 5, @today), DATEADD(DAY, 12, @today), CASE WHEN RotationSeq % 2 = 0 THEN 'VAC' ELSE 'TRAIN' END
    FROM dbo.Staff WHERE RotationSeq % 17 = 0 OR RotationSeq % 13 = 0;
    DELETE a FROM dbo.ShiftAssignments a JOIN dbo.LeaveRequests l ON l.StaffId = a.StaffId
    WHERE a.ShiftDate BETWEEN l.FromDate AND l.ToDate;

    EXEC dbo.usp_ArchiveOldRoster @Days = 42;
END
GO
