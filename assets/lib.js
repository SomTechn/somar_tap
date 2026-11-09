// Utilidades compartidas por todas las páginas
import { db } from './config.js';

export const $  = (sel, root = document) => root.querySelector(sel);
export const $$ = (sel, root = document) => [...root.querySelectorAll(sel)];

export const RUBROS = [
  { id: 'comida',     label: 'Comida',     icon: '🍽️', hint: 'Comedores, baleadas, pollo, cafetería' },
  { id: 'ropa',       label: 'Ropa',       icon: '👕', hint: 'Tallas y colores' },
  { id: 'zapatos',    label: 'Zapatos',    icon: '👟', hint: 'Números y colores' },
  { id: 'accesorios', label: 'Accesorios', icon: '💍', hint: 'Bisutería, cosméticos, celulares' },
  { id: 'servicios',  label: 'Servicios',  icon: '🛠️', hint: 'Reparación, costura, a domicilio' },
  { id: 'otros',      label: 'Otros',      icon: '🛍️', hint: 'Repostería, regalos, abarrotería' },
];

export const METHOD_LABEL = {
  transferencia: 'Transferencia', deposito: 'Depósito', tigo_money: 'Tigo Money', efectivo: 'Efectivo',
};

export const money = (n) =>
  'L ' + Number(n || 0).toLocaleString('es-HN', { minimumFractionDigits: 0, maximumFractionDigits: 2 });

export const fmtDate = (d) =>
  d ? new Date(d).toLocaleDateString('es-HN', { day: 'numeric', month: 'short', year: 'numeric' }) : '—';

export const daysLeft = (d) => Math.ceil((new Date(d) - Date.now()) / 86400000);

export const esc = (s) =>
  String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

export function slugify(text) {
  return String(text)
    .normalize('NFD').replace(/[̀-ͯ]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9\s-]/g, '')
    .trim()
    .replace(/[\s_]+/g, '-')
    .replace(/-+/g, '-')
    .replace(/^-|-$/g, '')
    .slice(0, 40);
}

// Mensajes de error en español, sin jerga técnica
export function friendlyError(err) {
  const m = (err?.message || String(err || '')).toLowerCase();
  if (m.includes('invalid login credentials')) return 'Correo o contraseña incorrectos.';
  if (m.includes('email not confirmed')) return 'Confirma tu correo con el enlace que te enviamos y vuelve a intentar.';
  if (m.includes('user already registered')) return 'Ese correo ya tiene cuenta. Inicia sesión.';
  if (m.includes('password should be at least')) return 'La contraseña debe tener al menos 6 caracteres.';
  if (m.includes('rate limit') || m.includes('too many')) return 'Demasiados intentos. Espera un minuto y vuelve a intentar.';
  if (m.includes('failed to fetch') || m.includes('network')) return 'Sin conexión. Revisa tu internet.';
  if (err?.message) return err.message; // los mensajes de nuestras funciones ya vienen en español
  return 'Ocurrió un error. Intenta de nuevo.';
}

// Aviso flotante
export function toast(message, type = 'ok') {
  let box = $('#toasts');
  if (!box) {
    box = document.createElement('div');
    box.id = 'toasts';
    box.setAttribute('role', 'status');
    document.body.appendChild(box);
  }
  const el = document.createElement('div');
  el.className = `toast toast-${type}`;
  el.textContent = message;
  box.appendChild(el);
  setTimeout(() => el.classList.add('out'), 3600);
  setTimeout(() => el.remove(), 4000);
}

export function setBusy(button, busy, label) {
  if (!button) return;
  if (busy) {
    button.dataset.label = button.textContent;
    button.disabled = true;
    button.innerHTML = `<span class="spinner" aria-hidden="true"></span>${label || 'Un momento…'}`;
  } else {
    button.disabled = false;
    button.textContent = button.dataset.label || label || button.textContent;
  }
}

export async function getUser() {
  const { data } = await db.auth.getSession();
  return data.session?.user ?? null;
}

// Redirige a ingresar si no hay sesión
export async function requireUser() {
  const user = await getUser();
  if (!user) {
    location.replace('ingresar.html?next=' + encodeURIComponent(location.pathname.replace(/^\//, '')));
    throw new Error('sin sesión');
  }
  return user;
}

export async function getMyBusiness(userId) {
  const { data, error } = await db.from('businesses').select('*').eq('owner_id', userId).maybeSingle();
  if (error) throw error;
  return data;
}

export async function signOut() {
  await db.auth.signOut();
  location.replace('ingresar.html');
}
