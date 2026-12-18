import { useEffect, useRef, useState } from "react";
import { sceneCoordsToViewportCoords } from "@excalidraw/excalidraw";
import type { ExcalidrawImperativeAPI as API } from "@excalidraw/excalidraw/types";
import type { LiveRoom } from "../lib/collaboration/client";
import {
  memberColor,
  memberName,
  pointerColor,
} from "../lib/collaboration/members";

type Marker = {
  device: string;
  name: string;
  x: number;
  y: number;
  color: string;
  down: boolean;
};

// Excalidraw chooses its own cursor color from the socket ID. Draw the
// markers separately so the receiving editor can adapt them to its canvas.
export function RoomPointers({
  room,
  editor,
}: {
  room: LiveRoom;
  editor: API;
}) {
  const layer = useRef<HTMLDivElement>(null);
  const [markers, setMarkers] = useState<Marker[]>([]);
  useEffect(() => {
    let frame = 0;
    function paint() {
      frame = 0;
      const canvas =
        layer.current?.parentElement?.querySelector<HTMLCanvasElement>(
          "canvas.excalidraw__canvas.static",
        );
      if (!canvas) return;
      const rect = canvas.getBoundingClientRect();
      const ctx = canvas.getContext("2d");
      const state = editor.getAppState();
      const next: Marker[] = [];
      for (const [device, info] of room.cursors) {
        const member = room.state.members.find(
          (m) => m.device === device && m.role !== "pending",
        );
        if (!member || !info.pointer) continue;
        const pos = sceneCoordsToViewportCoords(
          { sceneX: info.pointer.x, sceneY: info.pointer.y },
          state,
        );
        const x = pos.x - rect.left,
          y = pos.y - rect.top;
        if (x < 0 || y < 0 || x >= rect.width || y >= rect.height) continue;
        let color = memberColor(member);
        try {
          const pixel = ctx?.getImageData(
            (x * canvas.width) / rect.width,
            (y * canvas.height) / rect.height,
            1,
            1,
          ).data;
          if (pixel?.[3])
            color = pointerColor(color, pixel, state.theme === "dark");
        } catch {
          // Cross-origin media may block pixel reads. Keep the contrasting outline.
        }
        next.push({
          device,
          x,
          y,
          color,
          name: memberName(member),
          down: info.button === "down",
        });
      }
      setMarkers(next);
    }
    const schedule = () => {
      if (!frame) frame = requestAnimationFrame(paint);
    };
    room.pointerChanged = schedule;
    schedule();
    const unsubscribe = editor.onChange(() => {
      if (room.cursors.size) schedule();
    });
    return () => {
      unsubscribe();
      cancelAnimationFrame(frame);
      room.pointerChanged = () => {};
    };
  }, [editor, room, room.state.members]);
  return (
    <div ref={layer} className="roomPointers" aria-hidden="true">
      {markers.map(({ device, name, x, y, color, down }) => {
        const ink = color === "#fff" ? "#111" : "#fff";
        return (
          <div key={device} className="roomPointer" style={{ left: x, top: y }}>
            <svg width="18" height="21" viewBox="0 0 18 21" overflow="visible">
              {down && <circle r="13" fill="none" stroke={color} />}
              <path
                d="M0 0L3 17L7 13L11 20L15 18L11 11L17 10Z"
                strokeLinejoin="round"
                stroke={ink}
                strokeWidth="1.5"
                fill={color}
              />
            </svg>
            <span style={{ background: color, color: ink }}>{name}</span>
          </div>
        );
      })}
    </div>
  );
}
