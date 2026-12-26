# Risk: PR #155

High. The change touches `.github/workflows/`. The token is the build's own, with read-only access. The app change only applies when a UI test passes `-uiTestLongRest`. It performs no outward action and has no migration.
