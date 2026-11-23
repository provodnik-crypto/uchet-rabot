import { openDialog } from '../components/AppDialog';

/** Вопрос «Да/Нет» перед необратимым действием — в дизайне приложения (вместо системного Alert). */
export function confirm(title: string, message: string, okText = 'Да'): Promise<boolean> {
  return openDialog({
    title,
    message,
    buttons: [
      { text: 'Отмена', style: 'cancel' },
      { text: okText, style: 'destructive' },
    ],
  }).then((index) => index === 1);
}
