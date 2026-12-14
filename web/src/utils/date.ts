import {
  format,
  formatDistanceToNowStrict,
  isSameDay,
  isToday,
  isYesterday,
} from "date-fns";
import { ru } from "date-fns/locale/ru";

export function formatChatTimestamp(value: string): string {
  const date = new Date(value);
  if (isToday(date)) {
    return format(date, "HH:mm");
  }
  if (isYesterday(date)) {
    return "Вчера";
  }
  return format(date, "d MMM", { locale: ru });
}

export function formatMessageTimestamp(value: string): string {
  return format(new Date(value), "HH:mm");
}

export function formatMessageDayLabel(value: string): string {
  const date = new Date(value);
  if (isToday(date)) {
    return "Сегодня";
  }
  if (isYesterday(date)) {
    return "Вчера";
  }
  return format(date, "EEEE, d MMMM", { locale: ru });
}

export function isSameMessageDay(left: string, right: string): boolean {
  return isSameDay(new Date(left), new Date(right));
}

export function formatRelativeStatus(value: string): string {
  return formatDistanceToNowStrict(new Date(value), {
    addSuffix: true,
    locale: ru,
  });
}
