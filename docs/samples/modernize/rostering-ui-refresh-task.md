Modernize the look and feel of the Contoso Rostering web app (Razor Pages, .NET 10) in `apps/contoso-roster-web-modernized`.

## Context
The app was migrated from ASP.NET Web Forms and still looks like 2013: flat tables, a dark blue bar, Verdana. It runs on
Azure App Service against Azure SQL Managed Instance; the time & attendance data comes from the TimeClock API, which now
runs on Azure Container Apps backed by Azure Database for PostgreSQL (no longer Oracle).

## What to do
1. **Visual refresh** of `Pages/Shared/_Layout.cshtml` and `wwwroot/css/site.css`, applied consistently to every page
   (Weekly roster, Coverage, Assign shift, Staff profile, Error):
   - Clean, modern hospital-style design: system font stack, generous spacing, light background, cards with subtle
     shadows and rounded corners, a top navigation bar that highlights the current page.
   - KPI tiles on the weekly roster (active staff, shifts today, leave requests, archived shifts) as cards.
   - Shift chips for M / E / N that keep the current colour meaning (morning, evening, night) with better contrast.
   - Coverage: status as badges (OK green, UNDERSTAFFED red), not full-row colouring.
   - Staff profile: two-column card layout (rota | time & attendance), responsive to a single column on narrow screens.
   - Accessible: WCAG AA contrast, visible focus states, semantic headings, `aria-current` on the active nav item.
2. **Fix the stale label** in `Pages/Staff.cshtml`: "Time & attendance (TimeClock / Oracle)" must become
   "Time & attendance (TimeClock)" - the data no longer comes from Oracle. Also show the source of each panel as a
   small caption ("Azure SQL Managed Instance", "TimeClock API").
3. Optional dark mode via `prefers-color-scheme`.

## Constraints
- **CSS only, no frameworks, no CDN, no JavaScript build step** - the app is deployed with `dotnet publish` and must
  work without internet access to third-party hosts. A small amount of vanilla JS is acceptable only if needed.
- Do not change page models, data access, routes, query strings, form field names or behaviour - markup and styling
  only. Keep the footer information (server, .NET version, last visit).
- Keep the existing tests in `apps/contoso-roster-web-modernized-tests` passing (`dotnet test`). Update assertions only
  where they check the old Oracle label or purely presentational markup, and say so in the PR.
- Include before/after notes in the PR description listing the pages changed.
