$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$router = Join-Path $root "lib\app\router.dart"
$shell = Join-Path $root "lib\core\widgets\management_shell.dart"

if (!(Test-Path $router) -or !(Test-Path $shell)) { throw "Bu BAT proje kökünde çalıştırılmalı." }

$r = Get-Content $router -Raw -Encoding UTF8
if ($r -notmatch "platform_admin/presentation/platform_companies_screen.dart") {
  $needle = "import '../features/auth/presentation/login_screen.dart';"
  $r = $r.Replace($needle, $needle + "`r`nimport '../features/platform_admin/presentation/platform_companies_screen.dart';`r`nimport '../features/platform_admin/presentation/set_password_screen.dart';")
}
if ($r -notmatch "path: '/set-password'") {
  $needle = "GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),"
  $r = $r.Replace($needle, $needle + "`r`n      GoRoute(path: '/set-password', builder: (context, state) => const SetPasswordScreen()),")
}
if ($r -notmatch "path: '/manager/platform-companies'") {
  $needle = "GoRoute(`r`n        path: '/admin-dashboard',"
  $route = "GoRoute(`r`n        path: '/manager/platform-companies',`r`n        builder: (context, state) => const PlatformCompaniesScreen(),`r`n      ),`r`n      "
  $r = $r.Replace($needle, $route + $needle)
}
# Allow invite password screen to open before normal role redirects.
if ($r -notmatch "matchedLocation, '/set-password'") {
  $needle = "if (_matchesRoute(matchedLocation, '/portal')) {"
  if ($r.Contains($needle)) {
    $r = $r.Replace($needle, "if (_matchesRoute(matchedLocation, '/set-password')) {`r`n    return null;`r`n  }`r`n`r`n  " + $needle)
  }
}
# Protect platform companies route for admin only if missing.
if ($r -notmatch "_matchesRoute\(\s*matchedLocation,\s*'/manager/platform-companies'") {
  $needle = "} else if (_matchesRoute(matchedLocation, '/manager/customers')) {"
  if ($r.Contains($needle)) {
    $guard = "} else if (_matchesRoute(`r`n        matchedLocation,`r`n        '/manager/platform-companies',`r`n      )) {`r`n        if (currentRole != AppRole.admin) {`r`n          return _fallbackRouteForRole(currentRole);`r`n        }`r`n      "
    $r = $r.Replace($needle, $guard + $needle)
  }
}
Set-Content $router $r -Encoding UTF8

$s = Get-Content $shell -Raw -Encoding UTF8
if ($s -notmatch "MOTUS Firmaları") {
  $needle = "_sideTile(context, _SideItem(Icons.people_alt_outlined, 'Müşteriler', '`$prefix/customers')"
  $idx = $s.IndexOf($needle)
  if ($idx -ge 0) {
    $insert = "if (role == AppRole.admin)`r`n                          _sideTile(`r`n                            context,`r`n                            const _SideItem(Icons.apartment_rounded, 'MOTUS Firmaları', '/manager/platform-companies'),`r`n                            accentColor: accentColor,`r`n                            accentIconColor: accentIconColor,`r`n                          ),`r`n                        "
    $s = $s.Insert($idx, $insert)
  } else { throw "Menü ekleme noktası bulunamadı. management_shell.dart sürümü beklenenden farklı." }
}
Set-Content $shell $s -Encoding UTF8
Write-Host "V81 Firma Yönetimi route/menu birleştirme tamam." -ForegroundColor Green
