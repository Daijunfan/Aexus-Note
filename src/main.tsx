import React, { lazy, Suspense } from 'react';
import ReactDOM from 'react-dom/client';
import './styles/index.css';
import { isSettingsWindow } from './api/settings-window';

const App = lazy(() => import('./App'));
const SettingsWindow = lazy(() => import('./components/shell/SettingsWindow').then((mod) => ({ default: mod.SettingsWindow })));

ReactDOM.createRoot(document.getElementById('root')!).render(
  <React.StrictMode>
    <Suspense fallback={null}>
      {isSettingsWindow() ? <SettingsWindow /> : <App />}
    </Suspense>
  </React.StrictMode>,
);
