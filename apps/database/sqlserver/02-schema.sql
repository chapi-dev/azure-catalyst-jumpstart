-- ContosoRoster schema. Deliberately "2000s style": TEXT/NTEXT/IMAGE, DATETIME, audit by
-- trigger, history archived into a second database (cross-database dependency).
USE ContosoRoster;
GO
IF OBJECT_ID('dbo.ShiftSwapRequests') IS NOT NULL DROP TABLE dbo.ShiftSwapRequests;
IF OBJECT_ID('dbo.ShiftAssignments') IS NOT NULL DROP TABLE dbo.ShiftAssignments;
IF OBJECT_ID('dbo.LeaveRequests') IS NOT NULL DROP TABLE dbo.LeaveRequests;
IF OBJECT_ID('dbo.Staff') IS NOT NULL DROP TABLE dbo.Staff;
IF OBJECT_ID('dbo.ShiftTypes') IS NOT NULL DROP TABLE dbo.ShiftTypes;
IF OBJECT_ID('dbo.Departments') IS NOT NULL DROP TABLE dbo.Departments;
IF OBJECT_ID('dbo.AuditLog') IS NOT NULL DROP TABLE dbo.AuditLog;
GO
CREATE TABLE dbo.Departments (
    DepartmentId  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Departments PRIMARY KEY,
    Code          VARCHAR(5)    NOT NULL CONSTRAINT UQ_Departments_Code UNIQUE,
    Name          NVARCHAR(60)  NOT NULL,
    Floor         NVARCHAR(20)  NULL,
    MinNurses     INT           NOT NULL,
    MinDoctors    INT           NOT NULL,
    MinAssistants INT           NOT NULL,
    SortOrder     INT           NOT NULL
);
CREATE TABLE dbo.ShiftTypes (
    ShiftCode     CHAR(1)       NOT NULL CONSTRAINT PK_ShiftTypes PRIMARY KEY,
    Name          NVARCHAR(30)  NOT NULL,
    StartTime     CHAR(5)       NOT NULL,
    EndTime       CHAR(5)       NOT NULL,
    Hours         DECIMAL(4,1)  NOT NULL,
    Color         VARCHAR(7)    NOT NULL
);
CREATE TABLE dbo.Staff (
    StaffId       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Staff PRIMARY KEY,
    EmployeeNo    VARCHAR(10)   NOT NULL CONSTRAINT UQ_Staff_EmployeeNo UNIQUE,
    FirstName     NVARCHAR(40)  NOT NULL,
    LastName      NVARCHAR(60)  NOT NULL,
    Role          VARCHAR(10)   NOT NULL CONSTRAINT CK_Staff_Role CHECK (Role IN ('DOCTOR','NURSE','NA')),
    DepartmentId  INT           NOT NULL CONSTRAINT FK_Staff_Departments REFERENCES dbo.Departments(DepartmentId),
    RotationSeq   INT           NOT NULL,
    Email         VARCHAR(120)  NULL,
    Phone         VARCHAR(20)   NULL,
    HireDate      DATETIME      NOT NULL,
    IsActive      BIT           NOT NULL CONSTRAINT DF_Staff_IsActive DEFAULT (1),
    Notes         TEXT          NULL,
    Photo         IMAGE         NULL
);
CREATE TABLE dbo.ShiftAssignments (
    AssignmentId  INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_ShiftAssignments PRIMARY KEY,
    StaffId       INT           NOT NULL CONSTRAINT FK_SA_Staff REFERENCES dbo.Staff(StaffId),
    DepartmentId  INT           NOT NULL CONSTRAINT FK_SA_Departments REFERENCES dbo.Departments(DepartmentId),
    ShiftDate     DATE          NOT NULL,
    ShiftCode     CHAR(1)       NOT NULL CONSTRAINT FK_SA_ShiftTypes REFERENCES dbo.ShiftTypes(ShiftCode),
    Status        VARCHAR(10)   NOT NULL CONSTRAINT DF_SA_Status DEFAULT ('PLANNED'),
    CreatedAt     DATETIME      NOT NULL CONSTRAINT DF_SA_CreatedAt DEFAULT (GETDATE()),
    Comments      NTEXT         NULL
);
CREATE UNIQUE INDEX UX_SA_Staff_Date_Shift ON dbo.ShiftAssignments(StaffId, ShiftDate, ShiftCode);
CREATE INDEX IX_SA_Date_Dept ON dbo.ShiftAssignments(ShiftDate, DepartmentId) INCLUDE (ShiftCode, StaffId);
CREATE TABLE dbo.LeaveRequests (
    LeaveId       INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_LeaveRequests PRIMARY KEY,
    StaffId       INT           NOT NULL CONSTRAINT FK_Leave_Staff REFERENCES dbo.Staff(StaffId),
    FromDate      DATE          NOT NULL,
    ToDate        DATE          NOT NULL,
    LeaveType     VARCHAR(10)   NOT NULL CONSTRAINT CK_Leave_Type CHECK (LeaveType IN ('VAC','SICK','TRAIN')),
    Status        VARCHAR(10)   NOT NULL CONSTRAINT DF_Leave_Status DEFAULT ('APPROVED')
);
CREATE TABLE dbo.ShiftSwapRequests (
    SwapId        INT IDENTITY(1,1) NOT NULL CONSTRAINT PK_Swaps PRIMARY KEY,
    AssignmentId  INT           NOT NULL CONSTRAINT FK_Swap_SA REFERENCES dbo.ShiftAssignments(AssignmentId),
    ToStaffId     INT           NOT NULL CONSTRAINT FK_Swap_Staff REFERENCES dbo.Staff(StaffId),
    Status        VARCHAR(10)   NOT NULL CONSTRAINT DF_Swap_Status DEFAULT ('PENDING'),
    RequestedAt   DATETIME      NOT NULL CONSTRAINT DF_Swap_RequestedAt DEFAULT (GETDATE())
);
CREATE TABLE dbo.AuditLog (
    AuditId       BIGINT IDENTITY(1,1) NOT NULL CONSTRAINT PK_AuditLog PRIMARY KEY,
    TableName     SYSNAME       NOT NULL,
    Action        CHAR(1)       NOT NULL,
    KeyValue      VARCHAR(50)   NOT NULL,
    ChangedAt     DATETIME      NOT NULL CONSTRAINT DF_AuditLog_ChangedAt DEFAULT (GETDATE()),
    ChangedBy     SYSNAME       NOT NULL CONSTRAINT DF_AuditLog_ChangedBy DEFAULT (SUSER_SNAME()),
    HostName      NVARCHAR(128) NULL CONSTRAINT DF_AuditLog_Host DEFAULT (HOST_NAME())
);
GO
USE ContosoRosterArchive;
GO
IF OBJECT_ID('dbo.ArchivedAssignments') IS NOT NULL DROP TABLE dbo.ArchivedAssignments;
GO
CREATE TABLE dbo.ArchivedAssignments (
    AssignmentId  INT          NOT NULL CONSTRAINT PK_ArchivedAssignments PRIMARY KEY,
    StaffId       INT          NOT NULL,
    DepartmentId  INT          NOT NULL,
    ShiftDate     DATE         NOT NULL,
    ShiftCode     CHAR(1)      NOT NULL,
    Status        VARCHAR(10)  NOT NULL,
    ArchivedAt    DATETIME     NOT NULL DEFAULT (GETDATE())
);
GO
