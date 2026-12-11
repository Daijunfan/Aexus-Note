import React from 'react';
import ReactDOM from 'react-dom/client';
import './styles/index.css';
import App from './App';
import { isSettingsWindow } from './api/settings-window';
import { SettingsWindow } from './components/shell/SettingsWindow';
ReactDOM.createRoot(document.getElementById('root')!).render(<React.StrictMode>{isSettingsWindow() ? <SettingsWindow /> : <App />}</React.StrictMode>);
