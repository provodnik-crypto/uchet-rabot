import { router, useIsFocused } from 'expo-router';
import { useEffect, useState } from 'react';
import { Pressable, StyleSheet, View } from 'react-native';
import { AppHeader, IconButton } from '../../components/AppHeader';
import { Avatar } from '../../components/Avatar';
import { BigButton } from '../../components/BigButton';
import { BottomTabs } from '../../components/BottomTabs';
import { Screen } from '../../components/Screen';
import { Section } from '../../components/Section';
import { PriorityPill, StatusPill } from '../../components/StatusPill';
import { Text } from '../../components/Text';
import { useAuth } from '../../lib/auth';
import { confirm } from '../../lib/confirm';
import { formatDate } from '../../lib/dates';
import { useEmployeeIcons } from '../../lib/employeeIcons';
import { useLegacyDraft } from '../../lib/legacyDraft';
import { monthName } from '../../lib/manager';
import { formatKop } from '../../lib/money';
import { holdText, myNotifications, myRequests, openRequests, previewText, requestCard, requestLabel } from '../../lib/requests';
import { myEntries, myMonthSummary, teamResult } from '../../lib/shift';
import { storeToday, takenDayNumber } from '../../lib/today';
import { TourTarget, useTour } from '../../lib/tour';
import { useFocusQuery } from '../../lib/useQuery';
import { colors, font, letterSpacing, lineHeight, opacity, radius, size, space, stroke, touch } from '../../theme';

/** Строка ленты «Что нового»: красная точка — вернули/отклонили/срочно, чёрная — сообщения и прочее. */
type FeedItem = { key: string; red?: boolean; title: string; text?: string | null; onPress: () => void };
const FEED_SHORT = 5;


/** «Добрый день» по времени магазина (Тюмень). */
function greeting(): string {
  const h = (new Date().getUTCHours() + 5) % 24;
  return h < 5 ? 'Доброй ночи' : h < 12 ? 'Доброе утро' : h < 18 ? 'Добрый день' : 'Добрый вечер';
}

export default function MasterHome() {
  const { me } = useAuth();
  const legacy = useLegacyDraft();
  const icons = useEmployeeIcons();
  const entriesQ = useFocusQuery(() => myEntries(14), { key: 'home:entries' });
  // свои счётчики — только чтобы понять, показывать обучение или «Что нового»; денег мастеру база не отдаёт
  const monthQ = useFocusQuery(myMonthSummary, { key: 'home:month' });
  const teamQ = useFocusQuery(teamResult, { key: 'home:team' });
  const mineQ = useFocusQuery(myRequests, { key: 'home:mine' });
  const notesQ = useFocusQuery(myNotifications, { key: 'home:notes' });
  // тот же список, что во вкладке «Заявки» (общий запас данных)
  const openQ = useFocusQuery(() => openRequests('', 'all'), { key: 'open:all:' });
  // активные заявки (максимум 3): сервер уже отсортировал — активные сверху
  const actives = mineQ.data?.filter((m) => m.status === 'in_work' && m.responsible) ?? [];
  const active = actives[0] ?? null;
  const cardsQ = useFocusQuery(() => Promise.all(actives.map((a) => requestCard({ id: a.id }))), {
    key: `cards:${actives.map((a) => a.id).join('+')}`,
    persist: false,
  });
  const [allFeed, setAllFeed] = useState(false);
  const { data: entries } = entriesQ;
  const { data: month } = monthQ;
  const { data: notes } = notesQ;
  const worksOf = (id: number) => {
    const c = cardsQ.data?.find((x) => x && x.id === id);
    return c ? c.works.filter((w) => w.status !== 'rejected').length : null;
  };
  const free = openQ.data?.filter((r) => r.status === 'waiting' && !r.to_contractor && (!r.assignee_id || r.mine)).length ?? null;
  const rejected = entries?.filter((e) => e.status === 'rejected').length ?? 0;

  const openCard = (id: number) => router.push({ pathname: '/req/[id]', params: { id: String(id) } });

  const feed: FeedItem[] = [
    ...(notes?.returned ?? [])
      .filter((n) => !actives.some((a) => a.id === n.id))
      .map((n) => ({
        key: `r${n.id}`,
        red: true,
        title: `Вернули на доработку ${requestLabel(n.number)}`,
        text: n.queued ? `В очереди: станет активной, когда отправите текущую. ${n.comment}` : n.comment,
        onPress: () => openCard(n.id),
      })),
    ...(notes?.urgent ?? []).map((n) => ({
      key: `s${n.id}`,
      red: true,
      title: `Срочно: ${requestLabel(n.number)}`,
      text: n.status === 'in_work' ? `Ваша заявка · ${n.operation ?? ''}` : `Свободна · ${n.operation ?? ''}`,
      onPress: () => openCard(n.id),
    })),
    ...(Array.isArray(notes?.reports) ? notes.reports : []).map((n) => ({
      key: `m${n.id}`,
      red: n.status === 'rejected',
      title:
        n.status === 'request'
          ? `По вашему сообщению создана заявка ${requestLabel(n.request_number)}`
          : n.status === 'contractor'
            ? 'Заявку передали подрядчику'
            : n.status === 'closed'
              ? 'Заявку закрыли по вашей просьбе'
              : 'МВСО ответил на ваше сообщение',
      text: n.status === 'rejected' ? `Отклонено: ${n.answer ?? '—'}` : n.answer ?? n.text,
      onPress: () => router.push('/req/report'),
    })),
    ...(notes?.unread ?? []).map((n) => ({
      key: `u${n.id}`,
      title: `Новое сообщение по ${requestLabel(n.number)}`,
      text: n.count > 1 ? `Новых: ${n.count}` : null,
      onPress: () => openCard(n.id),
    })),
    ...(rejected
      ? [{ key: 'rej', red: true, title: `Отклонено работ: ${rejected}`, text: 'Комментарий МВСО — в «Истории»', onPress: () => router.push('/history') }]
      : []),
    ...(mineQ.data ?? [])
      .filter((m) => !actives.some((a) => a.id === m.id) && !m.returned_comment && (m.status === 'paused' || !m.responsible))
      .map((m) => ({
        key: `p${m.id}`,
        title: m.responsible ? `${requestLabel(m.number)} приостановлена` : `Вы напарник: ${requestLabel(m.number)}`,
        text: m.responsible ? holdText(m.hold_reason, m.hold_number) : `Работы вносит ${m.responsible_name ?? 'мастер'}`,
        onPress: () => openCard(m.id),
      })),
  ];
  const shownFeed = allFeed ? feed : feed.slice(0, FEED_SHORT);

  const { autoStart } = useTour();
  const focused = useIsFocused();
  // Первый вход — обучение; уже работавшему мастеру после обновления — «Что нового».
  useEffect(() => {
    if (focused && entries && month) autoStart('master', entries.length > 0 || month.entries > 0 || month.pending > 0);
  }, [focused, entries, month, autoStart]);

  const team = teamQ.data;
  const sum = team ? formatKop(team.total_kop).replace(/\s?₽$/, '') : '…';
  const teamMonth = monthName(team?.month ?? storeToday()).split(' ')[0];

  return (
    <Screen
      status={[entriesQ, monthQ, teamQ, mineQ, notesQ, openQ, cardsQ]}
      frame
      tabs
      footer={<BottomTabs />}
      header={
        <AppHeader>
          <View style={styles.hello}>
            {me ? <Avatar name={me.displayName} icon={icons[me.id]} size={touch.icon} dark /> : null}
            <View style={styles.flex}>
              <Text style={styles.greet}>{greeting()}</Text>
              <Text style={styles.name} numberOfLines={1}>
                {me?.displayName.split(' ')[0]}
              </Text>
            </View>
            <TourTarget id="home.help">
              <IconButton icon="user" label="Профиль: помощь и выход" round onPress={() => router.push('/profile')} />
            </TourTarget>
          </View>
        </AppHeader>
      }
    >
      {/* ---------- Мои заявки в работе: до трёх карточек ---------- */}
      {actives.length ? (
        actives.map((a, idx) => {
          const returnedA = !!a.returned_comment;
          const dayA = takenDayNumber(a.taken_at ?? null);
          const worksA = worksOf(a.id);
          const card = (
            <View style={[styles.main, idx > 0 && styles.mainNext]}>
              <View style={styles.mainHead}>
                <Text style={styles.caps}>
                  {idx === 0 ? (actives.length > 1 ? `МОИ ЗАЯВКИ · ${actives.length} ИЗ 3` : 'МОЯ ЗАЯВКА СЕЙЧАС') : 'ЕЩЁ В РАБОТЕ'}
                </Text>
                <View style={styles.pills}>
                  <PriorityPill priority={a.priority} />
                  {returnedA ? <StatusPill tone="returned" label="Вернули" /> : <StatusPill tone="in_work" label="В работе" />}
                </View>
              </View>
              <View style={styles.mainBody}>
                <Text style={styles.number} selectable>
                  {requestLabel(a.number)}
                </Text>
                <Text style={styles.summary} numberOfLines={3}>
                  {a.operation || previewText(a.description) || 'Без описания'}
                </Text>
                {returnedA ? <Text style={styles.returned}>Что исправить: {a.returned_comment}</Text> : null}
                <Text style={styles.meta}>
                  {[worksA != null ? `Внесено работ: ${worksA}` : null, dayA ? `${dayA}-й день` : null].filter(Boolean).join(' · ') || 'В работе'}
                </Text>
                {a.pause_request ? <Text style={styles.meta}>Запрос на приостановку у МВСО</Text> : null}
              </View>
              {returnedA ? (
                <BigButton title="Исправить" variant="dark" size="big" onPress={() => openCard(a.id)} />
              ) : (
                <>
                  <BigButton title="Продолжить" variant="dark" size="big" onPress={() => openCard(a.id)} />
                  <BigButton title="Отправить на проверку" size="mid" disabled={worksA === 0} onPress={() => router.push({ pathname: '/req/send/[id]', params: { id: String(a.id) } })} />
                  {worksA === 0 ? <Text style={styles.meta}>Чтобы отправить, добавьте хотя бы одну работу.</Text> : null}
                </>
              )}
            </View>
          );
          return idx === 0 ? (
            <TourTarget key={a.id} id="home.active">
              {card}
            </TourTarget>
          ) : (
            <View key={a.id}>{card}</View>
          );
        })
      ) : (
        <TourTarget id="home.active">
          <View style={styles.main}>
            <Text style={styles.caps}>СЕЙЧАС ЗАЯВКИ В РАБОТЕ НЕТ</Text>
            <Text style={styles.number}>Свободных заявок: {free ?? '…'}</Text>
            <Text style={styles.meta}>Возьмите заявку — работы вносятся в её карточке.</Text>
            <BigButton title="Взять заявку" variant="dark" size="big" onPress={() => router.push('/req')} />
          </View>
        </TourTarget>
      )}

      {/* ---------- Результат команды за месяц: одна сумма на всех, без разбивки по людям ---------- */}
      <TourTarget id="home.month">
        <View style={styles.month} accessible accessibilityLabel={`Команда за ${teamMonth}: ${sum} рублей, заявок ${team?.requests ?? 0}, работ ${team?.entries ?? 0}`}>
          <View style={styles.monthRow}>
            <View style={styles.flex}>
              <Text style={styles.monthLabel}>Команда за {teamMonth}</Text>
              <Text style={styles.monthSum} numberOfLines={1} adjustsFontSizeToFit>
                {sum} <Text style={styles.rub}>₽</Text>
              </Text>
            </View>
            <View style={styles.monthRight}>
              <Text style={styles.monthMeta}>Заявок: {team?.requests ?? '…'}</Text>
              <Text style={styles.monthMeta}>Работ: {team?.entries ?? '…'}</Text>
            </View>
          </View>
          <Text style={styles.monthNote}>Всё, что команда магазина сделала за месяц и МВСО принял.</Text>
        </View>
      </TourTarget>

      {/* ---------- Что нового ---------- */}
      <TourTarget id="home.notices">
        <Section title="Что нового" right={feed.length > FEED_SHORT ? <FeedToggle all={allFeed} onPress={() => setAllFeed((x) => !x)} /> : null}>
          {shownFeed.length ? (
            shownFeed.map((n, i) => (
              <Pressable
                key={n.key}
                accessibilityRole="button"
                onPress={n.onPress}
                style={({ pressed }) => [styles.feedRow, i > 0 && styles.feedLine, pressed && styles.pressed]}
              >
                <View style={[styles.dot, n.red && styles.dotRed]} />
                <View style={styles.flex}>
                  <Text style={styles.feedTitle}>{n.title}</Text>
                  {n.text ? (
                    <Text style={styles.feedText} numberOfLines={2}>
                      {n.text}
                    </Text>
                  ) : null}
                </View>
              </Pressable>
            ))
          ) : (
            <Text style={styles.meta}>Новых событий нет</Text>
          )}
        </Section>
      </TourTarget>

      {/* ---------- Нет заявки на работу ---------- */}
      <View style={styles.extras}>
        <TourTarget id="req.planned">
          <BigButton title="Начать работу без заявки" variant="secondary" size="small" disabled={actives.length >= 3} onPress={() => router.push('/req/new')} />
        </TourTarget>
        {actives.length >= 3 ? <Text style={styles.meta}>Все 3 слота заняты — плановую работу начнёте, когда отправите одну из заявок на проверку.</Text> : null}
        <TourTarget id="req.report">
          <BigButton title="Сообщить о поломке" variant="secondary" size="small" onPress={() => router.push('/req/report')} />
        </TourTarget>
      </View>

      {legacy.draft ? (
        <Section title="Старая смена">
          <Text style={styles.feedTitle}>
            Неотправленная смена за {formatDate(legacy.draft.workDate)} · работ: {legacy.draft.entries.length}
          </Text>
          <Text style={styles.meta}>
            {legacy.sending ? 'Отправляется…' : legacy.error ? `Не отправилась: ${legacy.error}` : 'Осталась от старой версии приложения — отправится сама.'}
          </Text>
          {legacy.error ? (
            <>
              <BigButton title="Повторить" size="small" onPress={legacy.retry} />
              <BigButton
                title="Удалить"
                size="small"
                variant="secondary"
                onPress={async () => {
                  if (await confirm('Удалить старую смену?', 'Работы из неё не попадут на сервер. Если они нужны — внесите их в заявке заново.', 'Удалить')) legacy.remove();
                }}
              />
            </>
          ) : null}
        </Section>
      ) : null}
    </Screen>
  );
}

function FeedToggle({ all, onPress }: { all: boolean; onPress: () => void }) {
  return (
    <Pressable accessibilityRole="button" onPress={onPress} hitSlop={space.s12}>
      <Text style={styles.toggle}>{all ? 'Свернуть' : 'Все'}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  flex: { flex: 1 },
  pressed: { opacity: opacity.pressed },
  hello: { flexDirection: 'row', alignItems: 'center', gap: space.s12 },
  greet: { fontSize: font.small },
  name: { fontSize: font.header, fontWeight: '700' },
  main: { backgroundColor: colors.card, borderRadius: radius.card, padding: space.s18, gap: space.s12 },
  mainNext: { marginTop: space.s12 },
  mainHead: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: space.s8 },
  pills: { flexDirection: 'row', gap: space.s6 },
  mainBody: { gap: space.s4 },
  caps: { fontSize: font.caption, fontWeight: '700', letterSpacing: letterSpacing.caps },
  number: { fontSize: font.number, fontWeight: '700' },
  summary: { fontSize: font.body, lineHeight: lineHeight.body },
  returned: { fontSize: font.small, fontWeight: '700', color: colors.danger },
  meta: { fontSize: font.small, color: colors.secondary },
  month: { backgroundColor: colors.black, borderRadius: radius.card, paddingVertical: space.s16, paddingHorizontal: space.s18, gap: space.s6 },
  monthRow: { flexDirection: 'row', alignItems: 'center', gap: space.s12 },
  monthLabel: { fontSize: font.caption, color: colors.onDarkMuted },
  monthSum: { fontSize: font.sum, fontWeight: '700', color: colors.onDark },
  rub: { fontSize: font.header, color: colors.brand },
  monthRight: { alignItems: 'flex-end', gap: space.s2 },
  monthMeta: { fontSize: font.small, color: colors.onDark },
  monthNote: { fontSize: font.caption, color: colors.onDarkMuted },
  feedRow: { flexDirection: 'row', alignItems: 'flex-start', gap: space.s12, paddingVertical: space.s12 },
  feedLine: { borderTopWidth: stroke.hair, borderTopColor: colors.border },
  dot: { width: size.dot, height: size.dot, borderRadius: radius.round, backgroundColor: colors.black, marginTop: space.s6 },
  dotRed: { backgroundColor: colors.danger },
  feedTitle: { fontSize: font.list, fontWeight: '700' },
  feedText: { fontSize: font.small, color: colors.secondary },
  extras: { gap: space.s8 },
  toggle: { fontSize: font.small, fontWeight: '700', textDecorationLine: 'underline' },
});
