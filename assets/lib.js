// Utilidades compartidas por todas las páginas
import { db, APP } from './config.js';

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
    .normalize('NFD').replace(/[\u0300-\u036f]/g, '')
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

// ---------------------------------------------------------------------
// Fase 1 · catálogo y pedidos
// ---------------------------------------------------------------------

// Textos que cambian según el rubro (la "plantilla" de cada catálogo)
export const RUBRO_TEXT = {
  comida:     { notePh: 'Ej: sin cebolla, salsa aparte', optionsPh: 'Extras, Tamaño, Bebida', emptyIcon: '🍽️' },
  ropa:       { notePh: 'Ej: lo quiero para regalo',     optionsPh: 'Talla, Color',           emptyIcon: '👕' },
  zapatos:    { notePh: 'Ej: horma ancha',               optionsPh: 'Número, Color',          emptyIcon: '👟' },
  accesorios: { notePh: 'Ej: empaque de regalo',         optionsPh: 'Color, Modelo',          emptyIcon: '💍' },
  servicios:  { notePh: 'Ej: horario que te conviene',   optionsPh: 'Modalidad, Duración',    emptyIcon: '🛠️' },
  otros:      { notePh: 'Ej: escribir "Feliz cumpleaños"', optionsPh: 'Tamaño, Sabor',        emptyIcon: '🛍️' },
};

export const ORDER_STATUS = {
  nuevo:      { label: 'Nuevo',      badge: 'badge-warn' },
  confirmado: { label: 'Confirmado', badge: 'badge-brand' },
  preparando: { label: 'Preparando', badge: 'badge-brand' },
  listo:      { label: 'Listo',      badge: 'badge-ok' },
  en_camino:  { label: 'En camino',  badge: 'badge-brand' },
  entregado:  { label: 'Entregado',  badge: 'badge-gray' },
  cancelado:  { label: 'Cancelado',  badge: 'badge-bad' },
};

export const CUSTOMER_PAY = {
  efectivo: 'Efectivo', transferencia: 'Transferencia', tigo_money: 'Tigo Money', tarjeta: 'Tarjeta',
};

export const fmtTime = (d) =>
  new Date(d).toLocaleString('es-HN', { day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });

export const storeUrl = (slug) => `https://${APP.domain}/${slug}`;

// Texto blanco u oscuro según qué se lea mejor sobre el color del negocio
export function textOn(hex) {
  const n = parseInt(String(hex).slice(1), 16);
  const [r, g, b] = [(n >> 16) & 255, (n >> 8) & 255, n & 255].map((v) => {
    v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
  });
  return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.45 ? '#0d1f1c' : '#ffffff';
}

// Achica la foto en el teléfono antes de subirla (fotos de 4 MB → ~150 KB)
export async function compressImage(file, maxSide = 1200, quality = 0.82) {
  if (!file.type.startsWith('image/')) throw new Error('El archivo debe ser una foto');
  const bitmap = await createImageBitmap(file).catch(() => null);
  let img = bitmap;
  if (!img) {
    img = await new Promise((resolve, reject) => {
      const el = new Image();
      el.onload = () => resolve(el);
      el.onerror = () => reject(new Error('No se pudo leer la foto'));
      el.src = URL.createObjectURL(file);
    });
  }
  const w = img.width, h = img.height;
  const scale = Math.min(1, maxSide / Math.max(w, h));
  const canvas = document.createElement('canvas');
  canvas.width = Math.round(w * scale);
  canvas.height = Math.round(h * scale);
  canvas.getContext('2d').drawImage(img, 0, 0, canvas.width, canvas.height);
  const toBlob = (type) => new Promise((r) => canvas.toBlob(r, type, quality));
  let blob = await toBlob('image/webp');
  if (!blob || blob.type !== 'image/webp') blob = await toBlob('image/jpeg'); // Safari viejo
  if (!blob) throw new Error('No se pudo procesar la foto');
  return blob;
}

// Sube una foto al bucket público "media" dentro de la carpeta del negocio
export async function uploadMedia(businessId, file, prefix = 'p') {
  const blob = await compressImage(file);
  const ext = blob.type === 'image/webp' ? 'webp' : 'jpg';
  const path = `${businessId}/${prefix}-${Date.now()}-${Math.random().toString(36).slice(2, 7)}.${ext}`;
  const { error } = await db.storage.from('media').upload(path, blob, { contentType: blob.type, upsert: false });
  if (error) throw error;
  return db.storage.from('media').getPublicUrl(path).data.publicUrl;
}

// Borra una foto del bucket (si es nuestra). No falla si no se puede.
export async function removeMedia(url) {
  try {
    const marker = '/storage/v1/object/public/media/';
    const i = (url || '').indexOf(marker);
    if (i < 0) return;
    await db.storage.from('media').remove([decodeURIComponent(url.slice(i + marker.length))]);
  } catch { /* sin drama */ }
}

// Pestañas del panel del comercio
export function panelTabs(active) {
  const tabs = [
    ['panel.html', 'Inicio'],
    ['productos.html', 'Productos'],
    ['pedidos.html', 'Pedidos'],
  ];
  return `<nav class="tabs" aria-label="Secciones del panel">${tabs.map(([href, label]) =>
    `<a href="${href}" class="${href === active ? 'on' : ''}" ${href === active ? 'aria-current="page"' : ''}>${label}</a>`).join('')}</nav>`;
}
