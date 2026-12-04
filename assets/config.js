// =====================================================================
// Somar Tap · configuración única
// Este es el ÚNICO lugar donde se crea la conexión a Supabase.
// Todas las páginas la importan: import { db } from './assets/config.js'
// =====================================================================
import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';

export const SUPABASE_URL = 'PENDIENTE_URL';
export const SUPABASE_KEY = 'PENDIENTE_PUBLISHABLE_KEY';

export const db = createClient(SUPABASE_URL, SUPABASE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
});

export const APP = {
  name: 'Somar Tap',
  domain: 'somartap.com',
  supportWhatsapp: '50492431739', // ← número de soporte de Somar (sin + ni espacios)
};

// Cuentas donde los comercios pagan su plan. Edita con tus datos reales.
export const PAYMENT_ACCOUNTS = [
  { method: 'transferencia', label: 'Transferencia bancaria', detail: 'Banco ______ · Cuenta ______ · A nombre de ______' },
  { method: 'deposito',      label: 'Depósito',               detail: 'Misma cuenta bancaria' },
  { method: 'tigo_money',    label: 'Tigo Money',             detail: 'Número ____-____ · A nombre de ______' },
];
