import { MapPinned, MessageSquareText } from "lucide-react";
import { NavLink } from "react-router-dom";

export function WorkspaceSwitcher() {
  return (
    <div className="grid grid-cols-2 gap-2 rounded-[26px] border border-[var(--bf-border)] bg-[var(--bf-hover)] p-1.5">
      <NavLink
        to="/messenger"
        className={({ isActive }) =>
          `flex items-center justify-center gap-2 rounded-[20px] px-3 py-3 text-center text-sm font-medium transition ${
            isActive
              ? "bg-[var(--bf-raised)] text-[var(--bf-text)]"
              : "text-[var(--bf-muted)]"
          }`
        }
      >
        <MessageSquareText className="h-4 w-4" />
        Чаты
      </NavLink>
      <NavLink
        to="/map"
        className={({ isActive }) =>
          `flex items-center justify-center gap-2 rounded-[20px] px-3 py-3 text-center text-sm font-medium transition ${
            isActive
              ? "bg-[var(--bf-raised)] text-[var(--bf-text)]"
              : "text-[var(--bf-muted)]"
          }`
        }
      >
        <MapPinned className="h-4 w-4" />
        Карта
      </NavLink>
    </div>
  );
}
