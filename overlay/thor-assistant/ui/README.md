# Thor Assistant UI

Single-page React UI embedded in the Thor Assistant system app. The container
build (`scripts/in-container.sh`) runs `npm ci && npm run build` after
`apply_overlay` and before `m`, then copies `dist/index.html` to
`../assets/assistant.html` and `../assets/mapping.html`. npm and Vite run on a
scratch copy of `ui/` (the container filesystem, never `/tree`), so the lock file's
dependency code writes none of the sources the build consumes (tk-376a86). The
generated bundles, `node_modules` and `dist` are ignored and never committed.

Requirements: Node.js >= 22.12 (Vite 8). The build image installs Node.js 22
from the NodeSource repository; the host test builds the same bundle in a
temporary copy and checks it is a single self-contained ASCII file.

## Checks

The quality gate of the UI is a clean install from the lockfile followed by the
linter, the formatter check and the dependency audit:

    npm ci
    npm run lint
    npm run format:check
    npm audit --audit-level=high

`npm run format` rewrites the sources with Prettier. `scripts/gate-node.sh`,
run from the repository root, performs the same sequence for the node gate
stages. The two `// prettier-ignore` markers in `src/App.tsx` and
`src/components/mapping-keys.tsx` keep the aligned binding tables that
`tests/assistant/test.sh` reads verbatim; do not remove them without updating
that contract test.

## Input axes

Gamepad axes use Linux input codes: ABS_X/ABS_Y (0/1) for the left stick and
ABS_RX/ABS_RY (3/4) for the right stick. The `overlay/input` daemon mirrors the
source device's axes and ranges, so the right stick is not ABS_Z/ABS_RZ (2/5).
`ThorTopOverlay` forwards the matching `MotionEvent.AXIS_RX/AXIS_RY` values.
Layouts saved with the old codes must be rebound or translated.

## Template notes

This template provides a minimal setup to get React working in Vite with HMR and some Oxlint rules.

Currently, two official plugins are available:

- [@vitejs/plugin-react](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react) uses [Oxc](https://oxc.rs)
- [@vitejs/plugin-react-swc](https://github.com/vitejs/vite-plugin-react/blob/main/packages/plugin-react-swc) uses [SWC](https://swc.rs/)

## React Compiler

The React Compiler is not enabled on this template because of its impact on dev & build performances. To add it, see [this documentation](https://react.dev/learn/react-compiler/installation).

## Expanding the Oxlint configuration

If you are developing a production application, we recommend enabling type-aware lint rules by installing `oxlint-tsgolint` and editing `.oxlintrc.json`:

```json
{
  "$schema": "./node_modules/oxlint/configuration_schema.json",
  "plugins": ["react", "typescript", "oxc"],
  "options": {
    "typeAware": true
  },
  "rules": {
    "react/rules-of-hooks": "error",
    "react/only-export-components": ["warn", { "allowConstantExport": true }]
  }
}
```

See the [Oxlint rules documentation](https://oxc.rs/docs/guide/usage/linter/rules) for the full list of rules and categories.
