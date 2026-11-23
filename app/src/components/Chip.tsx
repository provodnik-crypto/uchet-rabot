import { type ReactNode } from 'react';
import { Pressable, StyleSheet } from 'react-native';
import { Text } from './Text';
import { colors, font, opacity, radius, space, stroke, touch } from '../theme';

type Props = {
  label: string;
  selected?: boolean;
  onPress: () => void;
  /** Картинка слева, например значок сотрудника. */
  left?: ReactNode;
  /** Выбранный чип красный («Заявка связана с безопасностью») — нельзя спутать с обычным выбором. */
  danger?: boolean;
};

export function Chip({ label, selected, onPress, left, danger }: Props) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ selected }}
      onPress={onPress}
      hitSlop={space.s6}
      style={({ pressed }) => [
        styles.chip,
        left ? styles.withLeft : null,
        selected && !danger && styles.selected,
        selected && danger ? styles.selectedDanger : null,
        pressed && { opacity: opacity.pressed },
      ]}
    >
      {left}
      <Text style={[styles.text, selected && !danger && styles.selectedText, selected && danger ? styles.selectedDangerText : null]}>
        {label}
      </Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  chip: {
    minHeight: touch.small,
    paddingHorizontal: space.s14,
    borderRadius: radius.chip,
    borderWidth: stroke.hair,
    borderColor: colors.border,
    backgroundColor: colors.card,
    justifyContent: 'center',
  },
  withLeft: { flexDirection: 'row', alignItems: 'center', gap: space.s6, paddingLeft: space.s4 },
  selected: { backgroundColor: colors.brand, borderColor: colors.brand },
  selectedDanger: { backgroundColor: colors.danger, borderColor: colors.danger },
  text: { fontSize: font.small },
  selectedText: { fontWeight: '700' },
  selectedDangerText: { fontWeight: '700', color: colors.white },
});
