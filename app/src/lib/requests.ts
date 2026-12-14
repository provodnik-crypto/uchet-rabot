// Заявки из ITSM: выбор файла, предпросмотр, загрузка, список для мастера, назначение.
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Platform } from 'react-native';
import { openDialog } from '../components/AppDialog';
import { parseItsmFile, type ItsmFile, type ItsmRow } from './itsm';
import { forgetLocalPhotos, photoFromBytes, toPayload, uploadAll, type DraftPhoto } from './workPhotos';
import { humanError } from './errors';
import { supabase } from './supabase';

async function rpc<T>(fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw error;
  return data as T;
}

// ---------- Файл ----------
/**
 * Руководитель выбирает файл; он читается прямо в память, без копии на телефоне.
 * null — выбор отменён.
 */
export async function pickItsmFile(): Promise<ItsmFile | null> {
  // Модули подключаются здесь: в старой версии приложения их нет — покажем понятное сообщение.
  let picker: typeof import('expo-document-picker');
  try {
    picker = require('expo-document-picker');
  } catch {
    throw new Error('Для загрузки файла нужна новая версия приложения. Установите её по ссылке от администратора.');
  }
  const res = await picker.getDocumentAsync({
    type: [
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      'application/vnd.ms-excel',
      'application/octet-stream',
    ],
    copyToCacheDirectory: false,
    multiple: false,
  });
  if (res.canceled || !res.assets?.length) return null;
  const asset = res.assets[0];
  let bytes: Uint8Array;
  if (Platform.OS === 'web') {
    const file = (asset as { file?: Blob }).file;
    if (!file) throw new Error('Не удалось прочитать файл');
    bytes = new Uint8Array(await file.arrayBuffer());
  } else {
    const fs: typeof import('expo-file-system') = require('expo-file-system');
    bytes = await new fs.File(asset.uri).bytes();
  }
  return parseItsmFile(bytes);
}

/**
 * Фото из файла → сжатые копии на телефоне, по номеру заявки. onProgress — «Готовлю фото: 3 из 6».
 * Картинку, которую телефон не смог открыть, пропускаем и считаем.
 */
export async function prepareItsmPhotos(
  rows: ItsmRow[],
  onProgress: (text: string | null) => void,
): Promise<{ photos: Record<string, DraftPhoto[]>; failed: number }> {
  const todo = rows.filter((r) => r.photos.length);
  const total = todo.reduce((n, r) => n + r.photos.length, 0);
  const photos: Record<string, DraftPhoto[]> = {};
  let done = 0;
  let failed = 0;
  for (const r of todo) {
    for (const img of r.photos) {
      onProgress(`Готовлю фото из файла: ${done + 1} из ${total}`);
      try {
        (photos[r.number] ??= []).push(await photoFromBytes(img.bytes, img.ext));
      } catch {
        failed++;
      }
      done++;
    }
  }
  onProgress(null);
  return { photos, failed };
}

/** Загрузить фото заявок и привязать к заявкам (у которых фото ещё нет). Вернёт, у скольких заявок фото добавлены, и ошибки. */
export async function uploadItsmPhotos(
  photos: Record<string, DraftPhoto[]>,
  onProgress: (text: string | null) => void,
): Promise<{ requests: number; failed: string[] }> {
  const numbers = Object.keys(photos).filter((n) => photos[n].length);
  const has = new Set(numbers.length ? await rpc<string[]>('requests_with_photos', { p_numbers: numbers }) : []);
  const todo = numbers.filter((n) => !has.has(n));
  let ok = 0;
  const failed: string[] = [];
  for (const [i, n] of todo.entries()) {
    onProgress(`Загружаю фото заявок: ${i + 1} из ${todo.length}`);
    try {
      const uploaded = await uploadAll(photos[n], () => {});
      if ((await rpc<number>('attach_request_photos', { p_number: n, p_photos: toPayload(uploaded) })) > 0) ok++;
    } catch {
      failed.push(n);
    }
  }
  onProgress(null);
  return { requests: ok, failed };
}

export const setRequestPhones = (rows: { number: string; phone: string }[]) =>
  rows.length ? rpc<number>('set_request_phones', { p: rows }) : Promise.resolve(0);

/** Фото из файла и рабочий телефон инициатора — для карточки заявки. */
export type RequestExtras = {
  contact_phone: string | null;
  /** Можно добавить фото: руководитель или мастер, у которого заявка в работе. */
  can_add?: boolean;
  photos: { id?: number; path: string; thumb_path: string; can_delete?: boolean }[];
};
export const requestExtras = (id: number) => rpc<RequestExtras | null>('request_extras', { p_id: id });

/** Фото к заявке (к уже имеющимся): загрузить в хранилище, затем записать. Вернёт, сколько фото у заявки. */
export async function addRequestPhotos(requestId: number, photos: DraftPhoto[], onProgress: (text: string | null) => void = () => {}) {
  return attachRequestPhotos(requestId, await uploadAll(photos, onProgress));
}
/** Записать уже загруженные фото к заявке. */
export const attachRequestPhotos = (requestId: number, uploaded: DraftPhoto[]) =>
  rpc<number>('add_request_photos', { p_id: requestId, p_photos: toPayload(uploaded) });
/**
 * Фото с формы новой заявки — сразу после создания. Заявка уже есть, поэтому при ошибке не роняем создание:
 * говорим, что фото можно добавить в карточке («Добавить фото»).
 */
export async function attachCreatedPhotos(requestId: number, number: string, photos: DraftPhoto[], onProgress: (text: string | null) => void) {
  if (!photos.length) return;
  try {
    await addRequestPhotos(requestId, photos, onProgress);
    forgetLocalPhotos(photos);
  } catch (e) {
    await openDialog({
      title: `${requestLabel(number)} создана, фото не сохранились`,
      message: `${humanError(e)}. Откройте заявку и нажмите «Добавить фото».`,
      buttons: [{ text: 'Понятно' }],
    });
  }
}
/** Помощники позиции (без основного исполнителя). Пусто — вся позиция основному. Доля — поровну внутри позиции. */
export const setWorkHelpers = (entryId: number, helperIds: number[]) =>
  rpc<void>('set_work_helpers', { p_entry: entryId, p_helper_ids: helperIds });
/** Разделить строку: quantity уходит в новую строку того же вида без помощников. */
export const splitMyWork = (entryId: number, quantity: number) => rpc<number>('split_my_work', { p_entry: entryId, p_quantity: quantity });
/** Помощники работы: исполнители, кроме основного. */
export const workHelperIds = (w: RequestWork, mainId: number | null | undefined) =>
  (w.performer_ids ?? []).filter((id) => id !== (w.main_id ?? mainId));
/** Удалить фото заявки: своё или (руководитель) любое. */
export const deleteRequestPhoto = (photoId: number) => rpc<void>('delete_request_photo', { p_photo_id: photoId });
/** Изменить название заявки: пустое нельзя, лишние пробелы убирает сервер. */
export const setRequestTitle = (id: number, title: string) => rpc<void>('set_request_title', { p_id: id, p_title: title });
/** Открытые заявки с фото — значок 📷 в списке. Старая база без функции — пусто. */
export const requestPhotoIds = () => rpc<number[]>('request_photo_ids').catch((): number[] => []);

// ---------- Предпросмотр и загрузка ----------
export type MissingRequest = {
  id: number;
  number: string;
  operation: string | null;
  description: string | null;
  registered_at: string | null;
  /** Статус, мастер и число работ: заявки у мастеров «Закрыть все» не закрывает. */
  status?: LifecycleStatus;
  master?: string | null;
  works?: number;
};
export type ImportContext = {
  today: string;
  first: boolean;
  last_import_at: string | null;
  window_from: string | null;
  window_to: string | null;
  existing: string[];
  missing: MissingRequest[];
  stores: { code: string; name: string }[];
};

export const importContext = (numbers: string[]) => rpc<ImportContext>('request_import_context', { p_numbers: numbers });

export type ImportRow = {
  number: string;
  store_code: string;
  service: string | null;
  operation: string | null;
  description: string;
  status: string | null;
  registered_at: string;
  requester: string | null;
  /** Срок ITSM («Время разрешения»), местное время. */
  due_at: string | null;
};
export type ImportPayload = {
  rows: ImportRow[];
  /** Сроки уже загруженных заявок (меняется только срок). */
  due_updates: { number: string; due_at: string }[];
  close_ids: number[];
  window_from: string | null;
  window_to: string | null;
  file_rows: number;
  existing_rows: number;
  outside_rows: number;
  error_rows: number;
};
export const importApply = (p: ImportPayload) =>
  rpc<{ import_id: number; inserted: number; skipped: number; closed: number }>('request_import_apply', { p });

// ---------- Список открытых заявок ----------
export type RequestFilter = 'all' | 'mine' | 'contractor' | 'paused';
// ---------- Статусы и приоритет ----------
export type LifecycleStatus = 'waiting' | 'in_work' | 'review' | 'accepted' | 'contractor' | 'paused' | 'cancelled';
export const lifecycleLabel: Record<LifecycleStatus, string> = {
  waiting: 'Ожидает',
  in_work: 'В работе',
  review: 'На проверке',
  accepted: 'Принята',
  contractor: 'У подрядчика',
  paused: 'Приостановлена',
  cancelled: 'Отменена',
};
/** 1 — срочно … 4 — низкий. */
export type Priority = 1 | 2 | 3 | 4;
export const priorityLabel: Record<Priority, string> = { 1: 'Срочно', 2: 'Высокий', 3: 'Обычный', 4: 'Низкий' };

export type OpenRequest = {
  id: number;
  number: string;
  service: string | null;
  operation: string | null;
  description: string | null;
  registered_at: string | null;
  requester_name: string | null;
  /** Отдел заявки (миграция 50). */
  department_name: string | null;
  assignee_id: number | null;
  assignee_name: string | null;
  to_contractor: boolean;
  /** Назначена мне или я взял. */
  mine: boolean;
  status: LifecycleStatus;
  priority: Priority;
  responsible_id: number | null;
  responsible_name: string | null;
  plan_minutes: number | null;
  spent_minutes: number;
  returned: boolean;
  /** Я напарник по заявке. */
  member: boolean;
  /** Новые сообщения и важные события от других. */
  unread: number;
  /** Срок ITSM, местное время. */
  due_at: string | null;
  /** Почему стоит на паузе (только у paused-заявок). */
  hold_reason: HoldReason | null;
};
export const openRequests = (q: string, filter: RequestFilter) =>
  rpc<OpenRequest[]>('open_requests', { q, p_filter: filter, p_limit: 300 });

// ---------- Карточка заявки ----------
export type RequestWork = {
  /** В новых версиях базы: для исправления и удаления своей работы. */
  id?: number;
  department_id?: number;
  price_item_id?: number | null;
  unit_id?: number;
  integer_only?: boolean;
  note?: string | null;
  category?: string | null;
  custom?: boolean;
  performer_ids?: number[];
  /** Мастер может исправить или удалить (его работа, заявка у него «В работе», руководитель ещё не трогал). */
  can_edit?: boolean;
  work_date: string;
  name: string;
  quantity: number;
  unit: string;
  status: 'priced' | 'pending' | 'rejected' | 'awaiting';
  performers: string | null;
  /** client_uuid смены, в которой внесена работа. */
  shift_uuid?: string;
  /** Основной исполнитель (кто внёс работу); остальные исполнители — помощники. */
  main_id?: number;
};
export type RequestCard = {
  id: number;
  number: string;
  source: 'manual' | 'itsm' | 'initiator';
  subject: string | null;
  service: string | null;
  operation: string | null;
  description: string | null;
  registered_at: string | null;
  due_at?: string | null;
  requester_name: string | null;
  is_open: boolean;
  state: 'open' | 'done' | null;
  to_contractor: boolean;
  assignee_id: number | null;
  assignee_name: string | null;
  mine: boolean;
  works: RequestWork[];
  status: LifecycleStatus;
  priority: Priority;
  /** Заявка связана с безопасностью (кнопка инициатора «Срочно…»). */
  safety?: boolean;
  plan_minutes: number | null;
  responsible_id: number | null;
  responsible_name: string | null;
  is_responsible: boolean;
  taken_at: string | null;
  sent_at: string | null;
  returned_comment: string | null;
  /** Почему приостановлена: срочная, вернули (ждёт очереди), подтверждённая приостановка. */
  hold_reason?: HoldReason | null;
  hold_number?: string | null;
  paused_at?: string | null;
  /** Мастер просит приостановить (ждёт решения руководителя). */
  pause_request?: string | null;
  pause_requested_at?: string | null;
  /** Плановая работа («Работа без заявки»). */
  is_planned?: boolean;
  /** Можно изменить название (руководитель — любую, мастер — свою, пока не на проверке). */
  can_edit_title?: boolean;
  title_edited_at?: string | null;
  /** Мои открытые просьбы по заявке руководителю: закрыть (не нужна), передать подрядчику. */
  open_asks?: ('close' | 'contractor')[];
  /** Фото результата, приложенные при отправке на проверку. */
  result_photos?: { path: string; thumb_path: string; at: string }[];
  /** Моя заявка «В работе» (если есть) — пока она есть, другую взять нельзя. */
  my_active?: { id: number; number: string } | null;
  /** Все активные заявки мастера (до 3) — для лимита «максимум 3 в работе». */
  my_actives?: { id: number; number: string }[] | null;
  members: { id: number; name: string }[];
  spent_minutes: number;
  time_by_day: { work_date: string; minutes: number; author: string; shift_uuid?: string }[];
  events: RequestEvent[];
  /** Файлы, приложенные инициатором (request_files). */
  files?: { path: string; name: string; size_bytes: number | null }[];
};
export type RequestEvent = {
  /** Есть в новых версиях базы (нужно, чтобы исправить или удалить сообщение). */
  id?: number;
  edited?: boolean;
  deleted?: boolean;
  kind:
    | 'take' | 'refuse' | 'send' | 'accept' | 'return' | 'priority' | 'assign' | 'responsible' | 'contractor' | 'plan' | 'migrate' | 'comment' | 'create'
    | 'pause_request' | 'pause' | 'pause_reject' | 'resume' | 'close' | 'cancel';
  at: string;
  from: LifecycleStatus | null;
  to: LifecycleStatus | null;
  comment: string | null;
  author: string | null;
  /** Моё сообщение или действие. */
  mine?: boolean;
};
export const eventLabel: Record<RequestEvent['kind'], string> = {
  take: 'Взял в работу',
  refuse: 'Отказался',
  send: 'Отправил на проверку',
  accept: 'Принял',
  return: 'Вернул',
  priority: 'Приоритет',
  assign: 'Назначение',
  responsible: 'Ответственный',
  contractor: 'Передал подрядчику',
  plan: 'Примерное время',
  migrate: 'Перенос в новую схему',
  comment: 'Сообщение',
  create: 'Создал заявку',
  pause_request: 'Просит приостановить',
  pause: 'Приостановлена',
  pause_reject: 'Приостановку отклонил',
  resume: 'Снова в работе',
  close: 'Закрыл заявку',
  cancel: 'Отменил заявку',
};

/** Подпись события; незнакомое (из новой версии базы) не роняет экран. */
export const eventText = (kind: string) => ((eventLabel as Record<string, string>)[kind] ?? 'Событие').toLowerCase();

export const requestCard = (ref: { id?: number; number?: string }) =>
  rpc<RequestCard | null>('request_card', { p_id: ref.id ?? null, p_number: ref.number ?? null });
/** Инициатор прикладывает файлы к открытой заявке (своей или своего отдела). */
export const addRequestFiles = (
  id: number,
  files: { path: string; name: string; size_bytes: number | null }[],
) => rpc<number>('add_request_files', { p_request: id, p_files: files });

/** Доп. поля заявки инициатора (к ответу request_card клиент добавляет сам). */
export type RequestExtraFields = {
  place: string | null;
  materials: string | null;
  urgent_reason: string | null;
  due_at: string | null;
  department_name: string | null;
  creator_name: string | null;
};

export const requestExtraFields = (id: number) => rpc<RequestExtraFields | null>('request_extra_fields', { p_id: id });

// ---------- Счётчики на главной мастера ----------
// «Новые» — загруженные после последнего просмотра списка; время просмотра хранится на телефоне.
const seenKey = (userId: number) => `requests-seen-v1:${userId}`;

export async function myRequestsBadge(userId: number): Promise<{ assigned: number; fresh: number }> {
  const since = await AsyncStorage.getItem(seenKey(userId)).catch(() => null);
  const rows = await rpc<{ assigned: number; fresh: number }[]>('my_requests_badge', { p_since: since });
  return rows[0] ?? { assigned: 0, fresh: 0 };
}

export function markRequestsSeen(userId: number) {
  AsyncStorage.setItem(seenKey(userId), new Date().toISOString()).catch(() => {});
}

/** Описание для списка: без вежливого вступления в начале («Добрый день!», «Здравствуйте,», «Прошу»…). */
export function previewText(text: string | null | undefined): string {
  let s = (text ?? '').trim();
  const lead = /^(добрый\s+(день|вечер)|доброе\s+утро|здравствуйте|приветствую|коллеги|прошу|просьба|просим|пожалуйста)[\s!.,:;–—-]*/i;
  for (let i = 0; i < 3 && lead.test(s); i++) s = s.replace(lead, '').trim();
  return s ? s.charAt(0).toUpperCase() + s.slice(1) : (text ?? '').trim();
}

// ---------- Жизненный цикл ----------
export type MyRequest = {
  id: number;
  number: string;
  operation: string | null;
  description: string | null;
  status: LifecycleStatus;
  priority: Priority;
  plan_minutes: number | null;
  spent_minutes: number;
  taken_at: string | null;
  returned_comment: string | null;
  responsible: boolean;
  responsible_name: string | null;
  unread: number;
  due_at: string | null;
  hold_reason?: HoldReason | null;
  hold_number?: string | null;
  pause_request?: string | null;
};
export const myRequests = () => rpc<MyRequest[]>('my_requests');
export const takeRequest = (id: number, planMinutes: number | null, memberIds: number[]) =>
  rpc<void>('take_request', { p_id: id, p_plan_minutes: planMinutes, p_member_ids: memberIds });
export const refuseRequest = (id: number, comment: string) => rpc<void>('refuse_request', { p_id: id, p_comment: comment });
export const sendRequestForReview = (id: number, comment: string | null) =>
  rpc<void>('send_request_for_review', { p_id: id, p_comment: comment });
export const acceptRequest = (id: number, comment: string | null) => rpc<void>('accept_request', { p_id: id, p_comment: comment });
export const returnRequest = (id: number, comment: string) => rpc<void>('return_request', { p_id: id, p_comment: comment });
export const setRequestPriority = (id: number, priority: Priority) => rpc<void>('set_request_priority', { p_id: id, p_priority: priority });
export const setRequestResponsible = (id: number, employeeId: number | null) =>
  rpc<void>('set_request_responsible', { p_id: id, p_employee: employeeId });
export const reviewCount = () => rpc<number>('review_count');

// ---------- Один путь мастера: работы в заявке, отправка с фото, плановая работа, сообщения ----------
/** Работа для сервера (как в смене): позиция прайса или своё название, объём, исполнители, фото.
 * Отдел с 25.11.2026 не передаётся — сервер берёт его из заявки (инициатор сам выбирает свой отдел);
 * поле оставлено необязательным для совместимости старых сборок. */
export type WorkPayload = {
  department_id?: number;
  price_item_id?: number;
  custom_name?: string;
  unit_id?: number;
  quantity: number;
  note: string | null;
  performer_ids: number[];
  photos: ReturnType<typeof import('./workPhotos').toPayload>;
  /** Одноразовый ключ нажатия: повтор после обрыва связи не создаёт дубль. */
  client_key?: string;
};
export const addRequestWork = (requestId: number, entry: WorkPayload, replaceId: number | null = null) =>
  rpc<number>('add_request_work', { p_request: requestId, p_entry: entry, p_replace: replaceId });
/** Руководитель: работы «ждут приёмки» заявки, которую не примут (подрядчик, закрытие) — засчитать мастеру или нет. */
export const settleRequestWorks = (id: number, credit: boolean) => rpc<number>('settle_request_works', { p_id: id, p_credit: credit });
export const deleteMyWork = (entryId: number) => rpc<void>('delete_my_work', { p_entry: entryId });
export const sendRequestForReviewPhotos = (id: number, comment: string | null, photos: unknown[]) =>
  rpc<void>('send_request_for_review_photos', { p_id: id, p_comment: comment, p_photos: photos });
export const startPlannedWork = (title: string, details: string | null) =>
  rpc<{ id: number; number: string }>('start_planned_work', { p_title: title, p_details: details });

export type ReportStatus = 'new' | 'read' | 'request' | 'rejected' | 'contractor' | 'closed';
export type MasterReport = {
  id: number;
  text: string;
  status: ReportStatus;
  answer: string | null;
  created_at: string;
  decided_at?: string | null;
  request_id: number | null;
  request_number: string | null;
  /** report — «Сообщить о поломке», contractor — передать подрядчику, close — закрыть заявку (не нужна). */
  kind?: 'report' | 'contractor' | 'close';
  /** Просьба по заявке: о какой. */
  about_request?: number | null;
  about_number?: string | null;
  unseen?: boolean;
  author?: string;
  photos: { path: string; thumb_path: string }[];
};
export const reportStatusText: Record<ReportStatus, string> = {
  new: 'Отправлено, МВСО ещё не открыл',
  read: 'МВСО прочитал',
  request: 'Создана заявка',
  rejected: 'Отклонено',
  contractor: 'Заявку передали подрядчику',
  closed: 'Заявку закрыли',
};
export const createMasterReport = (text: string, photos: unknown[]) => rpc<number>('create_master_report', { p_text: text, p_photos: photos });
export const myMasterReports = () => rpc<MasterReport[]>('my_master_reports');
export const markMyReportsSeen = () => rpc<void>('mark_my_reports_seen').catch(() => {});
export const listMasterReports = (open = true) => rpc<MasterReport[]>('list_master_reports', { p_open: open });
export const decideMasterReport = (id: number, action: 'read' | 'reject' | 'request' | 'contractor' | 'close', comment: string | null = null, title: string | null = null) =>
  rpc<{ id: number; number: string } | null>('decide_master_report', { p_id: id, p_action: action, p_comment: comment, p_title: title });

// ---------- Одна заявка в работе ----------
export type HoldReason = 'urgent' | 'returned' | 'pause' | 'materials';
/** Подпись приостановки для мастера и руководителя. */
export function holdText(reason: HoldReason | null | undefined, holdNumber?: string | null): string {
  if (reason === 'urgent') return `Приостановлена из-за срочной${holdNumber ? ` ${requestLabel(holdNumber)}` : ''} — вернётся в работу сама, когда срочную отправят на проверку`;
  if (reason === 'returned') return 'Вернули на доработку — в очереди: станет активной, как только вы отправите текущую';
  if (reason === 'pause') return 'Приостановлена с согласия МВСО';
  if (reason === 'materials') return 'Ждёт материалы';
  return 'Приостановлена';
}
export const requestPause = (id: number, reason: string) => rpc<void>('request_pause', { p_id: id, p_reason: reason });
export const decidePause = (id: number, approve: boolean, comment: string | null) =>
  rpc<void>('decide_pause', { p_id: id, p_approve: approve, p_comment: comment });
/** Мастер просит руководителя передать свою заявку подрядчику (уходит в «Сообщения от мастеров»). */
export const requestContractor = (id: number, reason: string) => rpc<number>('request_contractor', { p_id: id, p_reason: reason });
/** «Не могу выполнить»: нет материалов (сразу «Ждёт материалы»), заявка не нужна или нужен подрядчик (просьба руководителю). */
export type CantDoReason = 'materials' | 'not_needed' | 'contractor';
export const cantDo = (id: number, reason: CantDoReason, comment: string) => rpc<void>('cant_do', { p_id: id, p_reason: reason, p_comment: comment });
export const resumeRequest = (id: number) => rpc<void>('resume_request', { p_id: id });
export type MasterNow = {
  employee_id: number;
  display_name: string;
  request_id: number | null;
  number: string | null;
  operation: string | null;
  priority: Priority | null;
  taken_at: string | null;
  spent_minutes: number | null;
  plan_minutes: number | null;
  pause_request: string | null;
  paused: number;
  returned: boolean;
  /** Рабочих дней «В работе» (0 — взята сегодня). */
  work_days?: number | null;
};
export const mastersNow = () => rpc<MasterNow[]>('masters_now');
/** Порог «долго в работе», рабочих дней (настройка магазина). */
export const staleWorkDays = () => rpc<number>('stale_work_days');
export const setStaleWorkDays = (days: number) => rpc<void>('set_stale_work_days', { p_days: days });
/** «В работе 4 раб. дн.» / «взята сегодня». */
export const workDaysText = (d: number | null | undefined) => (d == null ? '' : d === 0 ? 'взята сегодня' : `в работе ${d} раб. дн.`);

// ---------- Переписка и уведомления ----------
export const addRequestComment = (id: number, text: string) => rpc<void>('add_request_comment', { p_id: id, p_text: text });
export const editRequestComment = (eventId: number, text: string) => rpc<void>('edit_request_comment', { p_event: eventId, p_text: text });
export const deleteRequestComment = (eventId: number) => rpc<void>('delete_request_comment', { p_event: eventId });
export const markRequestRead = (id: number) => rpc<void>('mark_request_read', { p_id: id }).catch(() => {});
export type Notifications = {
  unread: { id: number; number: string; count: number; refused?: boolean }[];
  returned?: { id: number; number: string; comment: string; queued?: boolean }[];
  urgent?: { id: number; number: string; operation: string | null; status: LifecycleStatus }[];
  /** Руководителю: заявок «В работе» без действий больше 3 рабочих дней. */
  stale?: number;
  /** Порог «долго в работе», рабочих дней. */
  stale_days?: number;
  /** Руководителю: запросов мастеров на приостановку. */
  pause_requests?: number;
  /** Руководителю: заявок «Ждёт материалы». */
  materials?: number;
  /** Руководителю: новых сообщений мастеров; мастеру — ответы на его сообщения. */
  reports?: number | { id: number; status: ReportStatus; text: string; answer: string | null; request_number: string | null }[];
  /** Разработчику (логин 60133303): непрочитанных сообщений обратной связи. */
  feedback?: number;
};
export const myNotifications = () => rpc<Notifications>('my_notifications');

// ---------- Руководитель ----------
/** Цены и суммы работ заявки — только руководителю (мастеру база не отдаёт). */
export type RequestMoney = {
  /** corrected_at — когда руководитель последний раз исправил объём или цену (✏️). */
  works: { id: number; unit_price_kop: number | null; total_kop: number | null; corrected_at?: string | null }[];
  /** Итог по работам с ценой, кроме отклонённых. */
  total_kop: number;
  /** Работ без цены (вне прайса, ждут оценки). */
  unpriced: number;
};
export const requestMoney = (id: number) => rpc<RequestMoney>('request_money', { p_id: id });

export const assignRequest = (id: number, employeeId: number | null, contractor: boolean) =>
  rpc<void>('assign_request', { p_id: id, p_employee_id: employeeId, p_contractor: contractor });
/** Закрыть (с причиной, если заявка не «Принята») или открыть снова. */
export const setRequestOpen = (id: number, open: boolean, comment?: string) =>
  rpc<void>('set_request_open', { p_id: id, p_open: open, p_comment: comment ?? null });
/** Отменить заявку (МВСО): работы не засчитываются мастерам, открыть снова нельзя. */
export const cancelRequest = (id: number, comment: string) =>
  rpc<void>('cancel_request', { p_id: id, p_comment: comment });

// ---------- Старые заявки: закрыть пачкой ----------
export type OldRequest = { id: number; number: string; operation: string | null; description: string | null; registered_at: string };
export const oldOpenRequests = (before: string) => rpc<OldRequest[]>('old_open_requests', { p_before: before });
/** Открытые заявки сотрудника — перед отключением. */
export const employeeOpenRequests = (employeeId: number) =>
  rpc<{ requests: { id: number; number: string; status: LifecycleStatus; awaiting: number }[]; assigned: number }>('employee_open_requests', { p_emp: employeeId });
/** Снять заявки с сотрудника перед отключением; credit — засчитать ли работы «ждут приёмки» (null — их нет). */
export const releaseEmployeeRequests = (employeeId: number, credit: boolean | null) =>
  rpc<number>('release_employee_requests', { p_emp: employeeId, p_credit: credit });
/** Сколько старых заявок пропущено: они у мастеров (в работе, на паузе, на проверке). */
export const oldOpenSkipped = (before: string) => rpc<number>('old_open_skipped', { p_before: before });
export const closeOldRequests = (before: string) => rpc<number>('close_old_requests', { p_before: before });

/** Номер для показа: простой номер ручной заявки — «№ 12», номер ITSM — как есть. */
export function requestLabel(number: string | null | undefined): string {
  if (!number) return '';
  return /^\d+$/.test(number) ? `№ ${number}` : number;
}

// ---------- Ручные заявки ----------
export const createManualRequest = (title: string, details: string | null, assigneeId: number | null) =>
  rpc<{ id: number; number: string; queued?: boolean }>('create_manual_request', { p_title: title, p_details: details, p_assignee: assigneeId });

/** «2026-10-09 14:05:00» → «09.10.2026 14:05». */
export function formatRegistered(ts: string | null | undefined): string {
  if (!ts) return '—';
  const [d, t] = ts.replace('T', ' ').split(' ');
  const [y, m, day] = d.split('-');
  return `${day}.${m}.${y}${t ? ' ' + t.slice(0, 5) : ''}`;
}

/** Срок ITSM (местное время магазина, «ГГГГ-ММ-ДД ЧЧ:ММ:СС») → текст и признак «просрочена». */
export function dueState(dueAt: string | null | undefined): { text: string; overdue: boolean } | null {
  if (!dueAt) return null;
  const local = dueAt.replace('T', ' ').slice(0, 19);
  const now = new Date(Date.now() + 5 * 60 * 60 * 1000).toISOString().replace('T', ' ').slice(0, 19);
  return { text: formatRegistered(local), overdue: local < now };
}

/** Отметка времени базы (UTC) → «09.10.2026 14:05» по Тюмени (UTC+5). */
export function formatStoreTime(iso: string): string {
  const d = new Date(new Date(iso).getTime() + 5 * 60 * 60 * 1000).toISOString();
  return formatRegistered(`${d.slice(0, 10)} ${d.slice(11, 16)}`);
}
