import { router } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { BackHandler, FlatList, Pressable, SectionList, StyleSheet, View } from 'react-native';
import { Text } from '../../../components/Text';
import { BigButton } from '../../../components/BigButton';
import { Card } from '../../../components/Card';
import { Chip } from '../../../components/Chip';
import { Field } from '../../../components/Field';
import { Screen } from '../../../components/Screen';
import { StateView } from '../../../components/StateView';
import { Avatar } from '../../../components/Avatar';
import {
  listDepartmentCounts,
  listEmployeesPage,
  PAGE_SIZE,
  type DepartmentCount,
  type EmployeeRow,
} from '../../../lib/employees';
import { listActiveDepartments } from '../../../lib/shift';
import { useEmployeeIcons } from '../../../lib/employeeIcons';
import { useFocusQuery } from '../../../lib/useQuery';
import { colors, font, space, touch } from '../../../theme';

type RoleFilter = 'all' | 'master' | 'manager' | 'initiator';
const ROLE_CHIPS: { value: RoleFilter; label: string }[] = [
  { value: 'all', label: 'Все' },
  { value: 'initiator', label: 'Инициаторы' },
  { value: 'master', label: 'Мастера' },
  { value: 'manager', label: 'МВСО' },
];

type Dept = { id: number; name: string };
type Section = { title: string; data: EmployeeRow[] };

/**
 * Экран «Сотрудники» (только МВСО). Первый уровень — список отделов (жалоба 24.11:
 * «большого списка быть не должно»): тап по отделу — сотрудники этого отдела.
 * Поиск и фильтры роли/«не вошли» переключают на общий список результатами поиска.
 */
export default function EmployeesScreen() {
  const icons = useEmployeeIcons();
  const [search, setSearch] = useState('');
  const [dept, setDept] = useState<Dept | null>(null);
  const [role, setRole] = useState<RoleFilter>('all');
  const [noAcc, setNoAcc] = useState(false);
  const [deptList, setDeptList] = useState<Dept[]>([]);
  const [extra, setExtra] = useState<EmployeeRow[]>([]);
  const [loadingMore, setLoadingMore] = useState(false);

  const browsing = !search.trim() && role === 'all' && !noAcc && !dept;

  const countsQ = useFocusQuery(listDepartmentCounts, { key: 'department-counts' });
  const counts = new Map<number, DepartmentCount>((countsQ.data ?? []).map((c) => [c.department_id, c]));

  const key = browsing ? 'employees:idle' : `employees:${search}:${dept?.id ?? ''}:${role}:${noAcc}`;
  const query = useFocusQuery(
    () =>
      browsing
        ? Promise.resolve([] as EmployeeRow[])
        : listEmployeesPage({ search, department: dept?.id, role: role === 'all' ? null : role, noAccount: noAcc ? true : null }),
    { key, debounceMs: 300 },
  );
  const { data, error, loading } = query;
  const rows = data ?? [];
  useEffect(() => setExtra([]), [key]);

  // Полный список отделов — первый уровень экрана.
  useEffect(() => {
    let alive = true;
    listActiveDepartments()
      .then((list) => {
        if (alive) setDeptList(list.map((d) => ({ id: d.id, name: d.name })));
      })
      .catch(() => {});
    return () => {
      alive = false;
    };
  }, []);

  // Системный «Назад» внутри отдела возвращает к списку отделов (образец — shift/work.tsx).
  useEffect(() => {
    if (!dept) return;
    const sub = BackHandler.addEventListener('hardwareBackPress', () => {
      setDept(null);
      return true;
    });
    return () => sub.remove();
  }, [dept]);

  const hasMore = rows.length + extra.length >= PAGE_SIZE;
  const loadMore = useCallback(
    async (current: EmployeeRow[]) => {
      if (loadingMore || current.length < PAGE_SIZE || error || browsing) return;
      setLoadingMore(true);
      try {
        const next = await listEmployeesPage({
          search,
          department: dept?.id,
          role: role === 'all' ? null : role,
          noAccount: noAcc ? true : null,
          offset: current.length,
        });
        setExtra((x) => [...x, ...next]);
      } catch {
        // подгрузка не критична: список уже показан, повторится по следующему доскроллу
      } finally {
        setLoadingMore(false);
      }
    },
    [loadingMore, error, browsing, search, dept, role, noAcc],
  );

  const all = [...rows, ...extra];

  // Общий список (поиск/фильтры) — секциями по отделам, чтобы одинаковые имена различались.
  const sections: Section[] = (() => {
    const map = new Map<string, EmployeeRow[]>();
    for (const e of all) {
      const name = e.department ?? 'Без отдела';
      const list = map.get(name);
      if (list) list.push(e);
      else map.set(name, [e]);
    }
    return [...map.entries()]
      .sort((a, b) => a[0].localeCompare(b[0], 'ru'))
      .map(([title, list]) => ({ title: `${title} · ${list.length}`, data: list }));
  })();

  const header = (
    <View style={styles.header}>
      {dept ? (
        <Pressable
          accessibilityRole="button"
          accessibilityLabel="Вернуться к списку отделов"
          onPress={() => setDept(null)}
          hitSlop={{ top: space.s8, bottom: space.s8, left: space.s12, right: space.s12 }}
          style={styles.backBtn}
        >
          <Text style={styles.back}>‹ Все отделы</Text>
        </Pressable>
      ) : null}
      <Field label="Поиск: имя или LDAP" value={search} onChangeText={setSearch} placeholder="Например: Алексей или 6002…" />
      <View style={styles.chips}>
        {ROLE_CHIPS.map((c) => (
          <Chip key={c.value} label={c.label} selected={role === c.value} onPress={() => setRole(c.value)} />
        ))}
        <Chip label="Не вошли" selected={noAcc} onPress={() => setNoAcc((v) => !v)} />
      </View>
      <BigButton title="+ Добавить сотрудника" onPress={() => router.push('/employees/new')} />
    </View>
  );

  return (
    <Screen scroll={false} status={browsing ? countsQ : query} frame>
      {browsing ? (
        <FlatList
          data={deptList}
          keyExtractor={(d) => String(d.id)}
          keyboardShouldPersistTaps="handled"
          contentContainerStyle={styles.list}
          ListHeaderComponent={header}
          ListEmptyComponent={<Text style={styles.empty}>Отделы не загрузились — потяните экран вниз.</Text>}
          renderItem={({ item: d }) => {
            const c = counts.get(d.id);
            return (
              <Card onPress={() => setDept(d)} style={styles.deptCard}>
                <View style={styles.person}>
                  <View style={styles.flex}>
                    <Text numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.7}>
                      {d.name}
                    </Text>
                    <Text style={styles.sub}>
                      {[c ? `${c.total} чел.` : null, c && c.no_account > 0 ? `не вошли: ${c.no_account}` : null].filter(Boolean).join(' · ') || ' '}
                    </Text>
                  </View>
                  <Text style={styles.chevron}>›</Text>
                </View>
              </Card>
            );
          }}
        />
      ) : (
        <SectionList
          sections={sections}
          keyExtractor={(e) => String(e.id)}
          onEndReached={() => void loadMore(all)}
          onEndReachedThreshold={0.3}
          keyboardShouldPersistTaps="handled"
          contentContainerStyle={styles.list}
          ListHeaderComponent={header}
          renderSectionHeader={({ section }) => <Text style={styles.section}>{section.title}</Text>}
          renderItem={({ item: e }) => (
            <Card onPress={() => router.push({ pathname: '/employees/[id]', params: { id: String(e.id) } })}>
              <View style={styles.person}>
                <Avatar name={e.display_name} icon={icons[e.id]} size={touch.mid} />
                <View style={styles.flex}>
                  <Text style={[styles.name, !e.is_active && styles.off]} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.7}>
                    {e.display_name}
                  </Text>
                  <Text style={styles.sub} numberOfLines={1}>
                    {[e.position_name, e.ldap_code ? `LDAP ${e.ldap_code}` : 'без LDAP'].filter(Boolean).join(' · ')}
                  </Text>
                  <Text style={styles.role} numberOfLines={1}>
                    {[roleLabelOf(e), e.is_active ? (e.has_account ? 'есть учётка' : 'нет учётки') : 'Отключён'].filter(Boolean).join(' · ')}
                  </Text>
                </View>
              </View>
            </Card>
          )}
          ListEmptyComponent={
            !loading && !error ? <Text style={styles.empty}>Никого не найдено. Проверьте поиск и фильтры.</Text> : null
          }
          ListFooterComponent={loadingMore ? <Text style={styles.footer}>Загружаем…</Text> : null}
        />
      )}
    </Screen>
  );
}

function roleLabelOf(e: EmployeeRow): string {
  return e.role === 'master' ? 'Мастер' : e.role === 'manager' ? 'МВСО' : e.role === 'service' ? 'Служебный' : 'Инициатор';
}

const styles = StyleSheet.create({
  list: { gap: space.s8, paddingBottom: space.s24 },
  header: { gap: space.s8 },
  backBtn: { minHeight: touch.small, justifyContent: 'center' },
  back: { color: colors.secondary, fontWeight: '600' },
  deptCard: { padding: space.s12 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s6 },
  section: { fontSize: font.small, fontWeight: '700', color: colors.secondary, marginTop: space.s8 },
  person: { flexDirection: 'row', alignItems: 'center', gap: space.s12 },
  flex: { flex: 1 },
  name: { fontSize: font.body, fontWeight: '700' },
  off: { color: colors.muted, textDecorationLine: 'line-through' },
  sub: { fontSize: font.small, color: colors.muted },
  role: { fontSize: font.small, color: colors.muted },
  chevron: { color: colors.muted, fontSize: font.title, marginLeft: space.s4 },
  empty: { color: colors.muted, textAlign: 'center', marginTop: space.s32 },
  footer: { color: colors.muted, textAlign: 'center', paddingVertical: space.s8 },
});
