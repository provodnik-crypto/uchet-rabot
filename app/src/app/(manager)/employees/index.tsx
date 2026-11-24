import { router } from 'expo-router';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { SectionList, StyleSheet, View } from 'react-native';
import { Text } from '../../../components/Text';
import { BigButton } from '../../../components/BigButton';
import { Card } from '../../../components/Card';
import { Chip } from '../../../components/Chip';
import { Field } from '../../../components/Field';
import { PickerSheet, type PickerOption } from '../../../components/PickerSheet';
import { Screen } from '../../../components/Screen';
import { StateView } from '../../../components/StateView';
import { Avatar } from '../../../components/Avatar';
import { listEmployeesPage, PAGE_SIZE, type EmployeeRow } from '../../../lib/employees';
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

export default function EmployeesScreen() {
  const icons = useEmployeeIcons();
  const [search, setSearch] = useState('');
  const [dept, setDept] = useState<Dept | null>(null);
  const [role, setRole] = useState<RoleFilter>('all');
  const [noAcc, setNoAcc] = useState(false);
  const [deptPicker, setDeptPicker] = useState(false);
  const [deptList, setDeptList] = useState<Dept[]>([]);
  const [extra, setExtra] = useState<EmployeeRow[]>([]);
  const [loadingMore, setLoadingMore] = useState(false);

  const key = `employees:${search}:${dept?.id ?? ''}:${role}:${noAcc}`;
  const query = useFocusQuery(
    () => listEmployeesPage({ search, department: dept?.id, role: role === 'all' ? null : role, noAccount: noAcc ? true : null }),
    { key, debounceMs: 300 },
  );
  const { data, error, loading, reload } = query;
  const rows = data ?? [];
  useEffect(() => setExtra([]), [key]);

  // Полный список отделов — для дропдауна (368 человек / 38 отделов, ориентироваться нужно сразу).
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

  const hasMore = rows.length + extra.length >= PAGE_SIZE;
  const loadMore = useCallback(async () => {
    if (loadingMore || !hasMore || error) return;
    setLoadingMore(true);
    try {
      const next = await listEmployeesPage({
        search,
        department: dept?.id,
        role: role === 'all' ? null : role,
        noAccount: noAcc ? true : null,
        offset: rows.length + extra.length,
      });
      setExtra((x) => [...x, ...next]);
    } catch {
      // подгрузка не критична: список уже показан, повторится по следующему доскроллу
    } finally {
      setLoadingMore(false);
    }
  }, [loadingMore, hasMore, error, search, dept, role, noAcc, rows.length, extra.length]);

  const all = [...rows, ...extra];

  // Разбивка на секции по отделам (жалоба 24.11: «огромный список, ориентироваться невозможно»).
  const sections = useMemo<Section[]>(() => {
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
  }, [all]);

  const deptOptions: PickerOption<number | null>[] = [
    { value: null, label: 'Все отделы' },
    ...deptList.map((d) => ({ value: d.id as number | null, label: d.name })),
  ];

  return (
    <Screen scroll={false} status={query} frame>
      <SectionList
        sections={sections}
        keyExtractor={(e) => String(e.id)}
        onEndReached={loadMore}
        onEndReachedThreshold={0.3}
        keyboardShouldPersistTaps="handled"
        contentContainerStyle={styles.list}
        ListHeaderComponent={
          <View style={styles.header}>
            <Field label="Поиск: имя или LDAP" value={search} onChangeText={setSearch} placeholder="Например: Алексей или 6002…" />
            <Card onPress={() => setDeptPicker(true)} style={styles.deptCard}>
              <Text numberOfLines={1}>{dept ? dept.name : 'Все отделы ▾'}</Text>
            </Card>
            <View style={styles.chips}>
              {ROLE_CHIPS.map((c) => (
                <Chip key={c.value} label={c.label} selected={role === c.value} onPress={() => setRole(c.value)} />
              ))}
              <Chip label="Не вошли" selected={noAcc} onPress={() => setNoAcc((v) => !v)} />
            </View>
            <BigButton title="+ Добавить сотрудника" onPress={() => router.push('/employees/new')} />
          </View>
        }
        renderSectionHeader={({ section }) => (
          <Text style={styles.section}>{section.title}</Text>
        )}
        renderItem={({ item: e }) => (
          <Card onPress={() => router.push({ pathname: '/employees/[id]', params: { id: String(e.id) } })}>
            <View style={styles.person}>
              <Avatar name={e.display_name} icon={icons[e.id]} size={touch.mid} />
              <View style={styles.flex}>
                <Text style={[styles.name, !e.is_active && styles.off]} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.7}>
                  {e.display_name}
                </Text>
                <Text style={styles.sub} numberOfLines={1}>
                  {e.ldap_code ? `LDAP ${e.ldap_code}` : 'без LDAP'}
                </Text>
                <Text style={styles.role} numberOfLines={1}>
                  {[roleLabelOf(e), e.is_active ? (e.has_account ? 'есть учётка' : 'нет учётки') : 'Отключён'].filter(Boolean).join(' · ')}
                </Text>
              </View>
            </View>
          </Card>
        )}
        ListEmptyComponent={
          !loading && !error ? (
            <Text style={styles.empty}>Никого не найдено. Проверьте поиск и фильтры.</Text>
          ) : null
        }
        ListFooterComponent={loadingMore ? <Text style={styles.footer}>Загружаем…</Text> : null}
      />
      <PickerSheet
        visible={deptPicker}
        title="Отдел"
        options={deptOptions}
        selected={dept ? [dept.id] : []}
        onPick={(v) => {
          setDept(v == null ? null : deptList.find((d) => d.id === v) ?? null);
          setDeptPicker(false);
        }}
        onClose={() => setDeptPicker(false)}
      />
    </Screen>
  );
}

function roleLabelOf(e: EmployeeRow): string {
  return e.role === 'master' ? 'Мастер' : e.role === 'manager' ? 'МВСО' : e.role === 'service' ? 'Служебный' : 'Инициатор';
}

const styles = StyleSheet.create({
  list: { gap: space.s8, paddingBottom: space.s24 },
  header: { gap: space.s8 },
  deptCard: { padding: space.s12 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: space.s6 },
  section: { fontSize: font.small, fontWeight: '700', color: colors.secondary, marginTop: space.s8 },
  person: { flexDirection: 'row', alignItems: 'center', gap: space.s12 },
  flex: { flex: 1 },
  name: { fontSize: font.body, fontWeight: '700' },
  off: { color: colors.muted, textDecorationLine: 'line-through' },
  sub: { fontSize: font.small, color: colors.muted },
  role: { fontSize: font.small, color: colors.muted },
  empty: { color: colors.muted, textAlign: 'center', marginTop: space.s32 },
  footer: { color: colors.muted, textAlign: 'center', paddingVertical: space.s8 },
});
