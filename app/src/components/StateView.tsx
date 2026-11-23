import { ActivityIndicator, StyleSheet, View } from 'react-native';
import { Text } from './Text';
import { colors, font, space } from '../theme';
import { BigButton } from './BigButton';

/**
 * Индикатор загрузки или ошибка с кнопкой «Повторить».
 * `empty` — текст, когда загрузка прошла, но данных нет (UX-10 из аудита 22.11.2026):
 * без него экраны без своего empty-текста дают белое место.
 */
export function StateView({ loading, error, onRetry, empty }: { loading: boolean; error: string | null; onRetry: () => void; empty?: string }) {
  if (error) {
    return (
      <View style={styles.box}>
        <Text style={styles.error}>{error}</Text>
        <BigButton title="Повторить" onPress={onRetry} />
      </View>
    );
  }
  if (loading) return <ActivityIndicator size="large" color={colors.black} style={{ marginTop: space.s32 }} />;
  if (empty) return <Text style={styles.empty}>{empty}</Text>;
  return null;
}

const styles = StyleSheet.create({
  box: { gap: space.s12 },
  empty: { color: colors.muted, fontSize: font.body, marginTop: space.s32, textAlign: 'center' },
  error: { color: colors.danger, fontSize: font.body },
});
