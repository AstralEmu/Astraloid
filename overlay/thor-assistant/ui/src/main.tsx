import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './index.css'
import { initSystemTheme } from './lib/palette'
import App from './App.tsx'

// The system palette and the light/dark class must be on <html> before the
// first paint, otherwise the panel flashes the fallback colours.
initSystemTheme()

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)
