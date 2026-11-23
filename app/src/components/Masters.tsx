import { ActivityIndicator, Pressable, StyleSheet, View } from 'react-native';
import type { Person } from '../lib/shift';
import type { QueryState } from '../lib/useQuery';
import { colors, font, space, touch } from '../theme';
import { Text } from './Text';

/**
 * Состояние списка мастеров для панелей с чипами (UX-05 из аудита 22.11.2026):
 * пока грузится — индикатор; не загрузилось — «Список мастеров не загрузился» с «Повторить».
 * Когда данные есть, ничего не рисует: чипы показывает сам экран, обновление в фоне — молча.
 */
export function MastersStatus({ q }: { q: QueryState<Person[]> }) {
  if (q.data) return null;
  if (q.loading) return <ActivityIndicator color={colors.black} style={styles.load} />;
  if (q.error)
    return (
      <View style={styles.box}>
        <Text style={styles.err}>Список мастеров не загрузился</Text>
        <Pressable accessibilityRole="button" accessibilityLabel="Повторить загрузку списка мастеров" style={styles.retry} onPress={() => void q.reload()}>
          <Text style={styles.retryText}>Повторить</Text>
        </Pressable>
      </View>
    );
  return null;
}

const styles = StyleSheet.create({
  box: { gap: space.s2 },
  err: { color: colors.danger, fontSize: font.small },
  load: { marginVertical: space.s8 },
  retry: { minHeight: touch.small, justifyContent: 'center' },
  retryText: { color: colors.secondary, fontSize: font.small, fontWeight: '600' },
});
