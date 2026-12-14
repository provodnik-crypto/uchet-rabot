import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { StyleSheet, View } from 'react-native';
import { Text } from '../../../components/Text';
import { BigButton } from '../../../components/BigButton';
import { Card } from '../../../components/Card';
import { Chip } from '../../../components/Chip';
import { Field } from '../../../components/Field';
import { FileLink } from '../../../components/FileLink';
import { RequestFeed } from '../../../components/RequestFeed';
import { RequestExtras } from '../../../components/RequestExtras';
import { RequestTitle } from '../../../components/RequestTitle';
import { WorksMoney } from '../../../components/WorksMoney';
import { Screen } from '../../../components/Screen';
import { StateView } from '../../../components/StateView';
import { MastersStatus } from '../../../components/Masters';
import { confirm } from '../../../lib/confirm';
import { useAuth } from '../../../lib/auth';
import { formatDate } from '../../../lib/dates';
import { humanError } from '../../../lib/errors';
import { requestRow, updateRequest, type RequestRow } from '../../../lib/manager';
import {
  assignRequest,
  cancelRequest,
  formatRegistered,
  lifecycleLabel,
  priorityLabel,
  markRequestRead,
  requestCard,
  setRequestOpen,
  setRequestPriority,
  setRequestResponsible,
  type Priority, requestLabel, decidePause, holdText, resumeRequest } from '../../../lib/requests';
import { listMasters } from '../../../lib/shift';
import { supabase } from '../../../lib/supabase';
import { useFocusQuery } from '../../../lib/useQuery';
import { TourTarget } from '../../../lib/tour';
import { colors, font, radius, space, stroke } from '../../../theme';
import { DueLine } from '../../../components/DueLine';
import { settleBeforeLeaving } from '../../../lib/settle';

type InitiatorInfoRow = {
  creator_name: string | null;
  creator_grade: number | null;
  creator_work_phone: string | null;
  creator_mobile: string | null;
  department_name: string | null;
  place: string | null;
  materials: string | null;
  urgent_reason: string | null;
  rating_score: number | null;
  rating_comment: string | null;
  rated_at: string | null;
};

const GRADE_TEXT: Record<number, string> = { 1: 'сотрудник', 2: 'менеджер отдела', 3: 'руководитель сектора' };

/** Заявка, поданная инициатором из магазина: кто подал, отдел, телефоны, место, материалы. */
function InitiatorInfo({ requestId, dueAt }: { requestId: number; dueAt: string | null }) {
  const { data, error, loading, reload } = useFocusQuery(
    async () => {
      const r = await supabase.rpc('request_initiator_info', { p_id: requestId });
      return r.data as InitiatorInfoRow | null;
    },
    { key: `initinfo:${requestId}`, persist: false },
  );
  if (error) {
    return (
      <Card style={styles.card}>
        <Text style={styles.hint}>Не удалось загрузить данные заявки из магазина</Text>
      </Card>
    );
  }
  if (!data && loading) {
    return (
      <Card style={styles.card}>
        <Text style={styles.hint}>Загружаю…</Text>
      </Card>
    );
  }
  if (!data) return null;
  const lines: string[] = [];
  if (data.creator_name) {
    lines.push(`Подал: ${data.creator_name}${data.creator_grade ? ` (${GRADE_TEXT[data.creator_grade] ?? ''})` : ''}`);
  }
  if (data.department_name) lines.push(`Отдел: ${data.department_name}`);
  if (data.place) lines.push(`Где: ${data.place}`);
  if (dueAt) lines.push(`Желаемая дата: ${formatDate(dueAt)}`);
  if (data.creator_work_phone) lines.push(`Рабочий: ${data.creator_work_phone}`);
  if (data.creator_mobile) lines.push(`Мобильный: ${data.creator_mobile}`);
  if (data.urgent_reason) lines.push(`Почему срочно: ${data.urgent_reason}`);
  if (data.materials) lines.push(`Материалы: ${data.materials}`);
  return (
    <Card style={styles.card}>
      <Text style={styles.h}>Заявка из магазина</Text>
      {lines.map((t) => (
        <Text key={t} style={styles.body}>
          {t}
        </Text>
      ))}
      {data.rating_score ? (
        <View>
          <Text style={styles.body}>
            Оценка: <Text style={styles.closed}>{'★'.repeat(data.rating_score)}{'☆'.repeat(5 - data.rating_score)}</Text>
          </Text>
          {data.rating_comment ? <Text style={styles.body}>Комментарий: {data.rating_comment}</Text> : null}
        </View>
      ) : (
        <Text style={styles.hint}>Оценки ещё нет — появится, когда инициатор оценит.</Text>
      )}
      <Text style={styles.hint}>Рабочий телефон 031XXX и мобильный видите только вы. Мастеру они не показываются.</Text>
    </Card>
  );
}


/** Открывается из списка (данные строки в параметрах) или по номеру — из уведомлений на главной. */
export default function RequestScreen() {
  const { data, id, number } = useLocalSearchParams<{ id: string; data?: string; number?: string }>();
  // строка заявки всегда свежая (по id); снимок из списка — только чтобы сразу что-то показать
  const snapshot = data ? (JSON.parse(data) as RequestRow) : null;
  const { data: fresh, error, loading, reload } = useFocusQuery(() => requestRow(Number(id)), { key: `reqrow:${id}`, persist: false });
  const row = fresh ?? (snapshot && snapshot.id === Number(id) ? snapshot : null);
  void number;
  if (!row) {
    return (
      <Screen>
        {loading || error ? <StateView loading={loading} error={error} onRetry={reload} /> : <Text style={styles.meta}>Заявка не найдена</Text>}
      </Screen>
    );
  }
  return <RequestDetail r={row} />;
}

function RequestDetail({ r }: { r: RequestRow }) {
  const { me } = useAuth();
  const [subject, setSubject] = useState(r.subject ?? '');
  const cardQ = useFocusQuery(() => requestCard({ id: r.id }), { key: `card:${r.id}`, persist: false });
  const { data: card, reload: reloadCard } = cardQ;
  useFocusEffect(useCallback(() => void markRequestRead(r.id), [r.id]));
  const mastersQ = useFocusQuery(() => listMasters(me?.storeId));
  const [assignee, setAssignee] = useState<number | null>(r.assignee_id);
  const [contractor, setContractor] = useState(r.to_contractor);
  const [isOpen, setIsOpen] = useState(r.is_open);
  // после любых действий карточка перечитывается — назначение и «закрыта» берём из неё
  useEffect(() => {
    if (!card) return;
    setAssignee(card.assignee_id);
    setContractor(card.to_contractor);
    setIsOpen(card.is_open);
  }, [card]);
  const itsm = r.source === 'itsm';
  const [busy, setBusy] = useState<string | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  // Какое действие упало — чтобы показать ошибку рядом с его кнопками, а не вверху экрана.
  const [failedKey, setFailedKey] = useState<string | null>(null);
  const [rejectText, setRejectText] = useState('');

  async function save() {
    setBusy('save');
    setMessage(null);
    setFailedKey(null);
    try {
      await updateRequest(r.id, { subject: subject.trim() || null });
      router.back();
    } catch (e) {
      setMessage(humanError(e));
      setFailedKey('save');
    } finally {
      setBusy(null);
    }
  }

  async function run(key: string, fn: () => Promise<void>) {
    setBusy(key);
    setMessage(null);
    setFailedKey(null);
    try {
      await fn();
    } catch (e) {
      setMessage(humanError(e));
      setFailedKey(key);
    } finally {
      setBusy(null);
    }
  }

  const assign = async (employeeId: number | null, toContractor: boolean) => {
    if (busy) return;
    // случайное касание чипа не должно сразу отдавать заявку подрядчику или снимать назначение
    if (toContractor && !contractor) {
      const atMaster = card && (card.status === 'in_work' || card.status === 'paused') ? card.responsible_name : null;
      if (!(await confirm('Передать подрядчику?', atMaster ? `Заявка уйдёт от мастера ${atMaster}.` : 'Мастера перестанут её видеть как свободную.', 'Передать'))) return;
    }
    if (!toContractor && employeeId === null && (assignee || contractor)) {
      if (!(await confirm('Снять назначение?', 'Заявка станет свободной для всех мастеров.', 'Снять'))) return;
    }
    return run('assign', async () => {
      if (toContractor && !(await settleBeforeLeaving(r.id, 'Передать подрядчику', card))) return;
      await assignRequest(r.id, employeeId, toContractor);
      setAssignee(employeeId);
      setContractor(toContractor);
      reloadCard();
    });
  };

  /** Форма «Причина закрытия»: обязательна, пока заявка не «Принята» (её увидит инициатор). */
  const [closing, setClosing] = useState(false);
  const [closeReason, setCloseReason] = useState('');
  const needReason = card?.status !== 'accepted';

  async function toggleOpen() {
    if (isOpen) {
      if (needReason) {
        setClosing(true);
        return;
      }
      if (!(await confirm('Закрыть заявку?', 'Мастера перестанут видеть её в списке заявок.', 'Закрыть'))) return;
    }
    run('open', async () => {
      if (isOpen && !(await settleBeforeLeaving(r.id, 'Закрыть заявку', card))) return;
      await setRequestOpen(r.id, !isOpen);
      setIsOpen(!isOpen);
      setClosing(false);
      setCloseReason('');
      reloadCard();
    });
  }

  async function closeWithReason() {
    run('open', async () => {
      if (!(await settleBeforeLeaving(r.id, 'Закрыть заявку', card))) return;
      await setRequestOpen(r.id, false, closeReason.trim());
      setIsOpen(false);
      setClosing(false);
      setCloseReason('');
      reloadCard();
    });
  }

  /** Отменить заявку: работы не засчитываются мастерам (добавлены по ошибке и т.п.). */
  async function cancelWithReason() {
    if (!(await confirm('Отменить заявку?', 'Работы не будут засчитаны мастерам. Вернуть отмену будет нельзя.', 'Отменить'))) return;
    run('cancel', async () => {
      await cancelRequest(r.id, closeReason.trim());
      setIsOpen(false);
      setClosing(false);
      setCloseReason('');
      reloadCard();
    });
  }

  // Текст заявки: описание, а если его нет (инициаторские) — тема, но не дублируя заголовок
  const bodyText =
    (card ? card.description : r.description) ||
    ((card ? card.subject : r.subject) !== (card ? card.operation : r.operation) ? (card ? card.subject : r.subject) : null);

  return (
    <Screen status={cardQ} frame>
      <Text style={styles.number}>{requestLabel(r.number)}</Text>
      <Text style={styles.meta}>
        Работ по заявке: {r.entries}
        {r.since ? ` · в работе с ${formatDate(r.since)}` : ''}
        {r.carries ? ` · переносов: ${r.carries}` : ''}
      </Text>

      <Card style={styles.card}>
        <RequestTitle
          requestId={r.id}
          title={card ? card.operation : r.operation}
          canEdit={!!card?.can_edit_title}
          onSaved={(t) => {
            // «Тема (для себя)» совпадала с названием — сервер поменял и её
            if (subject.trim() === ((card ? card.operation : r.operation) ?? '').trim()) setSubject(t);
            reloadCard();
          }}
        />
        {itsm && r.service ? <Text style={styles.meta}>{r.service}</Text> : null}
        {bodyText ? <Text style={styles.body}>{bodyText}</Text> : null}
        <RequestExtras requestId={r.id} />
        {card?.files?.length ? (
          <View style={styles.files}>
            <Text style={styles.meta}>Файлы от инициатора:</Text>
            {card.files.map((f) => (
              <FileLink key={f.path} path={f.path} name={f.name} />
            ))}
          </View>
        ) : null}
        {itsm ? (
          <>
            <Text style={styles.meta}>
              {formatRegistered(r.registered_at)} · {r.requester ?? 'заявитель не указан'}
              {r.itsm_status ? ` · ${r.itsm_status}` : ''}
            </Text>
            <DueLine dueAt={r.due_at} status={r.status} isOpen={isOpen} />
          </>
        ) : null}
        {!isOpen ? <Text style={styles.closed}>{r.status === 'cancelled' ? 'Отменена' : 'Закрыта'}</Text> : null}
      </Card>

      {r.source === 'initiator' ? <InitiatorInfo requestId={r.id} dueAt={r.due_at} /> : null}

      {r.status === 'in_work' && r.work_days != null ? (
        <Card style={styles.card}>
          <Text style={styles.h}>{r.work_days === 0 ? 'Взята в работу сегодня' : `В работе ${r.work_days} раб. дн.`}</Text>
          {r.taken_at ? <Text style={styles.hint}>с {formatDate(r.taken_at.slice(0, 10))}, без выходных и праздников</Text> : null}
        </Card>
      ) : null}

      {itsm ? (
        <>
          <Card style={styles.card}>
            <Field
              label="Тема (для себя)"
              value={subject}
              onChangeText={setSubject}
              multiline
              hint="Мастер видит текст заявки из ITSM. Без имён, фамилий и телефонов."
            />
          </Card>
          <BigButton title="Сохранить" loading={busy === 'save'} disabled={!!busy} onPress={save} />
        </>
      ) : null}
      {message && failedKey !== 'priority' && failedKey !== 'resp' && failedKey !== 'cancel' && !(closing && failedKey === 'open') ? (
        <Text style={styles.err}>{message}</Text>
      ) : null}

      <TourTarget id="rdetail.state">
      <Card style={styles.card}>
        <Text style={styles.h}>
          Статус: {card ? lifecycleLabel[card.status] : lifecycleLabel[r.status]}
          {card?.responsible_name ? ` · ${card.responsible_name}` : ''}
        </Text>
        {card?.safety ? <Text style={styles.safetyNote}>Заявка по безопасности</Text> : null}
        {card?.pause_request ? (
          <View style={styles.pause}>
            <Text style={styles.pauseTitle}>Мастер просит приостановить</Text>
            <Text style={styles.body}>{card.pause_request}</Text>
            <Text style={styles.hint}>Пока вы не решили, заявка у мастера в работе и другую он взять не может.</Text>
            <BigButton
              title="Подтвердить — мастер свободен"
              loading={busy === 'pause-ok'}
              disabled={!!busy}
              onPress={() => run('pause-ok', async () => (await decidePause(r.id, true, null), reloadCard()))}
            />
            <Field label="Отклонить: почему нельзя" value={rejectText} onChangeText={setRejectText} multiline placeholder="Например: материалы привезут сегодня" />
            <BigButton
              title="Отклонить"
              variant="secondary"
              loading={busy === 'pause-no'}
              disabled={!!busy || rejectText.trim().length < 3}
              onPress={() => run('pause-no', async () => (await decidePause(r.id, false, rejectText.trim()), setRejectText(''), reloadCard()))}
            />
            <BigButton title="Передать подрядчику" variant="secondary" disabled={!!busy} onPress={() => assign(null, true)} />
          </View>
        ) : null}
        {card?.status === 'paused' ? (
          <View style={styles.pause}>
            <Text style={styles.pauseTitle}>{holdText(card.hold_reason, card.hold_number)}</Text>
            <BigButton
              title="Вернуть в работу"
              variant="secondary"
              loading={busy === 'resume'}
              disabled={!!busy}
              onPress={() => run('resume', async () => (await resumeRequest(r.id), reloadCard()))}
            />
            <Text style={styles.hint}>Если у мастера сейчас другая заявка в работе, вернуть не получится — сначала он её отправит.</Text>
          </View>
        ) : null}
        {card?.status === 'review' ? (
          <BigButton title="Проверить заявку" onPress={() => router.push({ pathname: '/review/[id]', params: { id: String(r.id) } })} />
        ) : null}
        {isOpen && card?.status !== 'accepted' ? (
          <>
            <Text style={styles.label}>Приоритет</Text>
            <View style={styles.chips}>
              {([1, 2, 3, 4] as Priority[]).map((p) => (
                <Chip
                  key={p}
                  label={priorityLabel[p]}
                  selected={(card?.priority ?? r.priority) === p}
                  onPress={() => !busy && run('priority', async () => (await setRequestPriority(r.id, p), reloadCard()))}
                />
              ))}
            </View>
            {message && failedKey === 'priority' ? <Text style={styles.err}>{message}</Text> : null}
          </>
        ) : null}
        {card && (card.status === 'in_work' || card.status === 'waiting' || card.status === 'paused') && isOpen ? (
          <>
            <Text style={styles.label}>{card.status === 'in_work' ? 'Переназначить или снять с мастера' : 'Отдать в работу мастеру'}</Text>
            <MastersStatus q={mastersQ} />
            <View style={styles.chips}>
              {card.status !== 'waiting' ? (
                <Chip
                  label="Снять с мастера"
                  onPress={async () => {
                    if (!(await confirm('Снять заявку с мастера?', `${card.responsible_name ?? 'Мастер'} больше не будет её вести, заявка снова «Ожидает».`, 'Снять'))) return;
                    run('resp', async () => (await setRequestResponsible(r.id, null), reloadCard()));
                  }}
                />
              ) : null}
              {(mastersQ.data ?? []).map((m) => (
                <Chip
                  key={m.id}
                  label={m.display_name}
                  selected={card.responsible_id === m.id}
                  onPress={async () => {
                    if (card.responsible_id === m.id) return;
                    if (card.status !== 'waiting' && !(await confirm('Переназначить заявку?', `Заявку поведёт ${m.display_name} вместо ${card.responsible_name ?? 'текущего мастера'}.`, 'Переназначить'))) return;
                    run('resp', async () => (await setRequestResponsible(r.id, m.id), reloadCard()));
                  }}
                />
              ))}
              {card.status === 'waiting' ? (
                <Chip label="Подрядчику" selected={!!r.to_contractor} onPress={async () => {
                  if (r.to_contractor) return;
                  await run('resp', async () => (await assign(null, true), reloadCard()));
                }} />
              ) : null}
            </View>
            <Text style={styles.hint}>{card.status === 'waiting' ? '«Подрядчику» — заявка уйдёт внешнему подрядчику, мастерам её не видно.' : '«Снять» — заявка снова «Ожидает». Мастер, которому переназначили, увидит её в «Мои заявки».'}</Text>
            <Text style={styles.hint}>
              У мастера до трёх заявок в работе. Занятому можно отдать только «Срочно» — одна его текущая приостановится и вернётся сама, когда он отправит срочную.
              «Снять» — заявка снова «Ожидает», мастер может взять другую.
            </Text>
            {message && failedKey === 'resp' ? <Text style={styles.err}>{message}</Text> : null}
          </>
        ) : null}
      </Card>
      </TourTarget>

      {card?.works.length ? <WorksMoney requestId={card.id} works={card.works} onChanged={reloadCard} /> : null}
      {card ? <RequestFeed requestId={card.id} events={card.events} onSent={reloadCard} /> : null}

      {closing ? (
        <Card style={styles.card}>
          <Text style={styles.pauseTitle}>Причина закрытия</Text>
          <Text style={styles.hint}>
            Её увидит инициатор в карточке своей заявки
            {card && (card.status === 'in_work' || card.status === 'paused')
              ? '; заявка будет снята с мастера и мастера перестанут видеть её в списке'
              : '; мастера перестанут видеть заявку в списке'}
            .
          </Text>
          <Field
            label="Почему закрываете"
            value={closeReason}
            onChangeText={setCloseReason}
            multiline
            maxLength={300}
            placeholder="Например: товар убрали из магазина, заявка не нужна"
          />
          {message && (failedKey === 'open' || failedKey === 'cancel') ? <Text style={styles.err}>{message}</Text> : null}
          <BigButton
            title="Закрыть заявку"
            variant="danger"
            loading={busy === 'open'}
            disabled={!!busy || closeReason.trim().length < 3}
            onPress={closeWithReason}
          />
          {card && card.status !== 'accepted' ? (
            <>
              <BigButton
                title="Отменить заявку"
                variant="secondary"
                loading={busy === 'cancel'}
                disabled={!!busy || closeReason.trim().length < 3}
                onPress={cancelWithReason}
              />
              <Text style={styles.hint}>
                «Отменить» — работы не будут засчитаны мастерам (например, добавленные по ошибке). Отмену нельзя вернуть, открыть снова тоже.
              </Text>
            </>
          ) : null}
          <BigButton
            title="Не закрывать"
            variant="secondary"
            disabled={!!busy}
            onPress={() => {
              setClosing(false);
              setCloseReason('');
            }}
          />
        </Card>
      ) : null}

      {/* Нижняя кнопка спрятана, пока открыто окно причины: две одинаковые «Закрыть заявку» сбивают —
          нижняя выглядит рабочей, но только открывает окно (жалоба МВСО 23.11, заявка № 114). */}
      {!closing ? (
        <BigButton
          title={isOpen ? (itsm ? 'Закрыть заявку (как в ITSM)' : 'Закрыть заявку') : 'Открыть снова'}
          variant={isOpen ? 'danger' : 'secondary'}
          loading={busy === 'open'}
          disabled={!!busy}
          onPress={toggleOpen}
        />
      ) : null}
    </Screen>
  );
}

const styles = StyleSheet.create({
  number: { fontSize: font.title, fontWeight: '800' },
  meta: { fontSize: font.small, color: colors.muted },
  body: { fontSize: font.body },
  closed: { fontSize: font.small, color: colors.danger, fontWeight: '700' },
  card: { gap: space.s12 },
  files: { gap: space.s4 },
  pause: { gap: space.s8, padding: space.s12, borderRadius: radius.card, borderWidth: stroke.outline, borderColor: colors.noteText, backgroundColor: colors.note },
  pauseTitle: { fontSize: font.body, fontWeight: '800', color: colors.noteText },
  h: { fontSize: font.body, fontWeight: '700' },
  label: { fontSize: font.small, fontWeight: '600', color: colors.muted },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s8 },
  hint: { fontSize: font.small, color: colors.muted },
  err: { color: colors.danger, fontSize: font.body },
  safetyNote: { color: colors.danger, fontSize: font.body, fontWeight: '700' },
});
