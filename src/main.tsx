import React from 'react';
import ReactDOM from 'react-dom/client';
import App from './App';
import { isSettingsWindow } from './api/settings-window';
import { SettingsWindow } from './components/shell/SettingsWindow';
import './styles/index.css';
ReactDOM.createRoot(document.getElementById('root')!).render(<React.StrictMode>{isSettingsWindow() ? <SettingsWindow /> : <App />}</React.StrictMode>);
