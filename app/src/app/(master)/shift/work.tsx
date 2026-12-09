import { router, useLocalSearchParams } from 'expo-router';
import { requestLabel } from '../../../lib/requests';
import { useEffect, useRef, useState } from 'react';
import { ActivityIndicator, BackHandler, FlatList, Pressable, StyleSheet, View } from 'react-native';
import { Text } from '../../../components/Text';
import { BigButton } from '../../../components/BigButton';
import { Card } from '../../../components/Card';
import { Icon } from '../../../components/Icon';
import { Screen } from '../../../components/Screen';
import { SearchBox } from '../../../components/SearchBox';
import { Segmented } from '../../../components/Segmented';
import { StateView } from '../../../components/StateView';
import { humanError } from '../../../lib/errors';
import { previewText, requestCard, type RequestCard } from '../../../lib/requests';
import { myWorkItems, searchWork, workTypes, type WorkItem, type WorkTypeRow } from '../../../lib/shift';
import { TourTarget } from '../../../lib/tour';
import { colors, font, iconSize, radius, space, stroke, touch } from '../../../theme';

type Tab = 'frequent' | 'recent' | 'types';
const tabLabel: Record<Tab, string> = { frequent: 'Часто', recent: 'Недавние', types: 'Виды' };

type Row = { type: 'item'; item: WorkItem } | { type: 'group'; label: string; count: number; workType: string };

export default function WorkPickerScreen() {
  // работа вносится в эту заявку
  const { requestId, number } = useLocalSearchParams<{ requestId?: string; number?: string }>();
  const [q, setQ] = useState('');
  const [tab, setTab] = useState<Tab>('frequent');
  const [workType, setWorkType] = useState<string | null>(null);
  const [rows, setRows] = useState<Row[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const types = useRef<WorkTypeRow[] | null>(null);
  const reqId = useRef(0);

  const searching = q.trim().length > 0;

  // Суть заявки над выбором работы: операция и описание.
  const [info, setInfo] = useState<RequestCard | null>(null);
  const [expanded, setExpanded] = useState(false);
  useEffect(() => {
    let alive = true;
    setInfo(null);
    setExpanded(false);
    if (requestId) requestCard({ id: Number(requestId) }).then((r) => alive && setInfo(r)).catch(() => {});
    return () => {
      alive = false;
    };
  }, [requestId]);

  useEffect(() => {
    const my = ++reqId.current;
    const run = async (): Promise<Row[]> => {
      if (searching) return (await searchWork(q, null, null, 60)).map((item) => ({ type: 'item', item }));
      if (tab !== 'types') return (await myWorkItems(tab)).map((item) => ({ type: 'item', item }));
      types.current ??= await workTypes();
      const all = types.current;
      if (!workType) {
        return all.map((t) => ({ type: 'group', label: t.name, count: Number(t.items), workType: t.name }));
      }
      return (await searchWork('', null, null, 200, workType)).map((item) => ({ type: 'item', item }));
    };
    setLoading(true);
    setError(null);
    const t = setTimeout(
      () =>
        run()
          .then((r) => my === reqId.current && setRows(r))
          .catch((e) => my === reqId.current && setError(humanError(e)))
          .finally(() => my === reqId.current && setLoading(false)),
      searching ? 250 : 0,
    );
    return () => clearTimeout(t);
  }, [q, searching, tab, workType, attempt]);

  const pick = (item: WorkItem) =>
    router.push({
      pathname: '/shift/entry',
      params: {
        requestId: requestId ?? '',
        itemId: String(item.id),
        name: item.short_name,
        category: [item.category, item.subcategory].filter(Boolean).join(' · '),
        unitId: String(item.unit_id),
        unitCode: item.unit_code,
        integerOnly: item.integer_only ? '1' : '0',
      },
    });

  const notInPrice = () => router.push({ pathname: '/shift/entry', params: { requestId: requestId ?? '', custom: '1', name: q.trim() } });

  const back = () => setWorkType(null);

  // Системный Назад поднимается на список видов, а не закрывает весь выбор работы (UX-20).
  // На корневом уровне и вне «Видов» ничего не перехватываем — Назад закрывает экран как раньше.
  useEffect(() => {
    if (searching || tab !== 'types' || !workType) return;
    const sub = BackHandler.addEventListener('hardwareBackPress', () => {
      back();
      return true;
    });
    return () => sub.remove();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [searching, tab, workType]);

  const emptyText = searching
    ? 'В прайсе ничего не нашлось. Нажмите «Работы нет в прайсе».'
    : tab === 'frequent' || tab === 'recent'
      ? 'Здесь появятся работы, которые вы вносили. Найдите работу поиском или во вкладке «Виды».'
      : 'Нет работ';

  return (
    <Screen scroll={false}>
      <FlatList
        data={rows}
        refreshing={false}
        onRefresh={() => setAttempt((n) => n + 1)}
        keyExtractor={(r, i) => (r.type === 'item' ? `i${r.item.id}` : `g${i}${r.label}`)}
        contentContainerStyle={styles.content}
        keyboardShouldPersistTaps="handled"
        ListHeaderComponent={
          <View style={styles.header}>
            <Text style={styles.request}>
              Заявка: {number ? requestLabel(number) : '—'}
            </Text>
            {info && (info.operation || info.description) ? (
              <TourTarget id="work.request">
                <Pressable
                  accessibilityRole="button"
                  accessibilityLabel={expanded ? 'Свернуть описание заявки' : 'Показать описание заявки полностью'}
                  onPress={() => setExpanded((e) => !e)}
                  style={styles.reqBox}
                >
                  {info.operation ? <Text style={styles.reqOp}>{info.operation}</Text> : null}
                  {info.description ? (
                    <Text style={styles.reqDesc} numberOfLines={expanded ? undefined : 3} selectable={expanded}>
                      {expanded ? info.description : previewText(info.description)}
                    </Text>
                  ) : null}
                  <Text style={styles.reqMore}>{expanded ? 'Свернуть' : 'Показать полностью'}</Text>
                </Pressable>
              </TourTarget>
            ) : null}
            <TourTarget id="work.search">
              <SearchBox label="Поиск работы" value={q} onChangeText={setQ} placeholder="Поиск работы, например розетка" autoCorrect={false} />
            </TourTarget>
            {!searching ? (
              <Segmented
                options={(Object.keys(tabLabel) as Tab[]).map((t) => ({ value: t, label: tabLabel[t] }))}
                value={tab}
                onChange={(t) => {
                  setTab(t);
                  setWorkType(null);
                }}
              />
            ) : null}
            {!searching && tab === 'types' && workType ? (
              <Pressable onPress={back} style={styles.crumb}>
                <Text style={styles.crumbText}>← {workType}</Text>
              </Pressable>
            ) : null}
            {error ? <StateView loading={false} error={error} onRetry={() => setAttempt((n) => n + 1)} /> : null}
          </View>
        }
        renderItem={({ item: r }) =>
          r.type === 'item' ? (
            <Card onPress={() => pick(r.item)} style={styles.item}>
              <Text style={styles.name}>{r.item.short_name}</Text>
              <Text style={styles.cat} numberOfLines={1}>
                {[r.item.category, r.item.subcategory].filter(Boolean).join(' · ')} · {r.item.unit_code}
              </Text>
            </Card>
          ) : (
            <Card
              onPress={() => {
                if (!workType) setWorkType(r.workType);
              }}
              style={styles.group}
            >
              <Text style={styles.groupName}>{r.label}</Text>
              <Text style={styles.count}>{r.count}</Text>
              <Icon name="chevronRight" size={iconSize.small} color={colors.muted} />
            </Card>
          )
        }
        ListEmptyComponent={loading ? null : <Text style={styles.empty}>{emptyText}</Text>}
        ListFooterComponent={loading ? <ActivityIndicator color={colors.black} style={{ margin: space.s16 }} /> : null}
      />
      <View style={styles.bottom}>
        <TourTarget id="work.custom">
          <BigButton title="Работы нет в прайсе" variant="secondary" onPress={notInPrice} />
        </TourTarget>
      </View>
    </Screen>
  );
}

const styles = StyleSheet.create({
  content: { padding: space.s16, paddingTop: space.s12, gap: space.s6, paddingBottom: space.s16 },
  header: { gap: space.s8, marginBottom: space.s2 },
  request: { fontSize: font.small, color: colors.secondary, fontWeight: '600' },
  reqBox: { backgroundColor: colors.card, borderRadius: radius.card, padding: space.s10, gap: space.s2, borderLeftWidth: stroke.outline, borderLeftColor: colors.brand },
  reqOp: { fontSize: font.small, fontWeight: '700' },
  reqDesc: { fontSize: font.body },
  reqMore: { fontSize: font.small, color: colors.secondary, fontWeight: '600', marginTop: space.s2 },
  crumb: { minHeight: touch.small, justifyContent: 'center' },
  crumbText: { fontSize: font.body, fontWeight: '700' },
  item: { gap: space.s2, minHeight: touch.min, justifyContent: 'center', paddingVertical: space.s10 },
  name: { fontSize: font.body, fontWeight: '600' },
  cat: { fontSize: font.small, color: colors.secondary },
  group: { flexDirection: 'row', alignItems: 'center', minHeight: touch.min, gap: space.s8, paddingVertical: space.s10 },
  groupName: { fontSize: font.body, fontWeight: '600', flex: 1 },
  count: { fontSize: font.caption, color: colors.secondary, backgroundColor: colors.bg, paddingHorizontal: space.s8, paddingVertical: space.s2, borderRadius: radius.chip, overflow: 'hidden' },
  empty: { color: colors.secondary, fontSize: font.body, textAlign: 'center', marginTop: space.s24 },
  bottom: { padding: space.s12, paddingHorizontal: space.s16, backgroundColor: colors.bg, borderTopWidth: stroke.hair, borderTopColor: colors.border },
});
