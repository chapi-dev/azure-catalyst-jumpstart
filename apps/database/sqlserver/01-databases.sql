-- Contoso General Hospital - Staff Rostering (staff rostering). Databases and logins (SQL Server 2016).
-- {{PASSWORD}} is replaced at build time with the lab password.
IF DB_ID('ContosoRoster') IS NULL CREATE DATABASE ContosoRoster;
GO
IF DB_ID('ContosoRosterArchive') IS NULL CREATE DATABASE ContosoRosterArchive;
GO
ALTER DATABASE ContosoRoster SET RECOVERY FULL;
GO
IF SUSER_ID('contoso_app') IS NULL
    CREATE LOGIN contoso_app WITH PASSWORD = '{{PASSWORD}}', CHECK_POLICY = OFF, DEFAULT_DATABASE = ContosoRoster;
GO
-- Login used by the Azure Catalyst appliance for SQL discovery and assessment.
IF SUSER_ID('catalyst_discovery') IS NULL
    CREATE LOGIN catalyst_discovery WITH PASSWORD = '{{PASSWORD}}', CHECK_POLICY = OFF;
GO
ALTER SERVER ROLE sysadmin ADD MEMBER catalyst_discovery;
GO
USE ContosoRoster;
GO
IF USER_ID('contoso_app') IS NULL CREATE USER contoso_app FOR LOGIN contoso_app;
ALTER ROLE db_datareader ADD MEMBER contoso_app;
ALTER ROLE db_datawriter ADD MEMBER contoso_app;
GRANT EXECUTE TO contoso_app;
GO
USE ContosoRosterArchive;
GO
IF USER_ID('contoso_app') IS NULL CREATE USER contoso_app FOR LOGIN contoso_app;
ALTER ROLE db_datareader ADD MEMBER contoso_app;
ALTER ROLE db_datawriter ADD MEMBER contoso_app;
GO
