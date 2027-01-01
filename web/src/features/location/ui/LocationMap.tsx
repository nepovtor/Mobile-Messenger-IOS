import { useEffect, useSyncExternalStore } from "react";
import { MapContainer, Marker, Popup, TileLayer, useMap } from "react-leaflet";
import L from "leaflet";
import type {
  ContactLocation,
  MyLocationShare,
} from "@/features/location/api/locationApi";
import { formatLocationUpdatedAt } from "@/utils/location";
import { Button } from "@/components/ui/Button";
import { getResolvedTheme, subscribeToTheme } from "@/shared/theme";

function buildMarker(label: string, own = false) {
  const marker = document.createElement("span");
  marker.className = own ? "bf-map-marker bf-map-marker-own" : "bf-map-marker";
  marker.textContent = label;
  return L.divIcon({
    className: "",
    html: marker,
    iconSize: [44, 44],
    iconAnchor: [22, 22],
    popupAnchor: [0, -22],
  });
}

function initials(name: string) {
  const parts = name.trim().split(/\s+/).filter(Boolean);
  if (parts.length >= 2) {
    return `${parts[0][0] ?? ""}${parts[1][0] ?? ""}`.toUpperCase();
  }
  return name.trim().slice(0, 2).toUpperCase() || "?";
}

export function LocationMap({
  center,
  myLocation,
  contacts,
  onOpenChat,
}: {
  center: [number, number];
  myLocation: MyLocationShare | null;
  contacts: ContactLocation[];
  onOpenChat: (contact: ContactLocation) => void;
}) {
  const theme = useSyncExternalStore(
    subscribeToTheme,
    getResolvedTheme,
    () => "dark",
  );
  return (
    <MapContainer
      center={center}
      zoom={12}
      scrollWheelZoom
      className="h-[min(560px,65dvh)] min-h-[320px] w-full rounded-2xl"
    >
      <RecenterMap center={center} />
      <TileLayer
        attribution='&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors &copy; CARTO'
        url={`https://{s}.basemaps.cartocdn.com/${theme === "light" ? "light_all" : "dark_all"}/{z}/{x}/{y}{r}.png`}
      />

      {myLocation?.sharingEnabled &&
      myLocation.latitude != null &&
      myLocation.longitude != null ? (
        <Marker
          position={[myLocation.latitude, myLocation.longitude]}
          icon={buildMarker("Я", true)}
        >
          <Popup>
            <div className="min-w-[min(13rem,100%)] space-y-3 p-4">
              <div>
                <p className="font-semibold text-[var(--bf-text)]">Вы</p>
                <p className="mt-1 text-sm text-[var(--bf-text)]">
                  Точка видна контактам, пока включено предоставление
                  геопозиции.
                </p>
              </div>
              <p className="text-xs text-[var(--bf-muted)]">
                {formatLocationUpdatedAt(myLocation.updatedAt)}
              </p>
            </div>
          </Popup>
        </Marker>
      ) : null}

      {contacts.map((contact) => (
        <Marker
          key={contact.userID}
          position={[contact.latitude, contact.longitude]}
          icon={buildMarker(initials(contact.displayName))}
        >
          <Popup>
            <div className="min-w-[min(13rem,100%)] space-y-3 p-4">
              <div>
                <p className="font-semibold text-[var(--bf-text)]">
                  {contact.displayName}
                </p>
                <p className="text-sm text-[var(--bf-text)]">{contact.phone}</p>
              </div>
              <div className="space-y-1 text-xs text-[var(--bf-muted)]">
                <p>{formatLocationUpdatedAt(contact.updatedAt)}</p>
                {contact.accuracy != null ? (
                  <p>Точность: ≈ {Math.round(contact.accuracy)} м</p>
                ) : null}
                {contact.isOutdated ? (
                  <p className="font-semibold text-[var(--bf-warning)]">
                    Геопозиция устарела
                  </p>
                ) : null}
              </div>
              <Button
                className="w-full px-3 py-2"
                onClick={() => onOpenChat(contact)}
              >
                Открыть чат
              </Button>
            </div>
          </Popup>
        </Marker>
      ))}
    </MapContainer>
  );
}

function RecenterMap({ center }: { center: [number, number] }) {
  const map = useMap();

  useEffect(() => {
    map.setView(center);
  }, [center, map]);

  return null;
}
