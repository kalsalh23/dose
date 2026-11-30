import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import { BrowserRouter, Routes, Route } from 'react-router-dom';
import CustomerApp from './customer/CustomerApp';
import AdminApp from './admin/AdminApp';
import OwnerTracker from './track/OwnerTracker';
import './index.css';

if ('serviceWorker' in navigator) {
  window.addEventListener('load', () => navigator.serviceWorker.register('/sw.js').catch(() => {}));
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <BrowserRouter>
      <Routes>
        <Route path="/*" element={<CustomerApp />} />
        <Route path="/admin" element={<AdminApp />} />
        <Route path="/track" element={<OwnerTracker />} />
      </Routes>
    </BrowserRouter>
  </StrictMode>
);