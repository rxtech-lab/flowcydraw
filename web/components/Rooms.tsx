import { t } from "../lib/i18n";
import { useState, useEffect } from "react";
import { Users, Link2, Lock } from "lucide-react";
import {
  device,
  api,
  login,
  LiveRoom,
  startRoom,
} from "../lib/collaboration/client";
import { type Scene, create } from "../lib/projects";
import Editor from "./Editor";
function SignIn() {
  return (
    <button className="primary" onClick={login}>
      {t("Sign in with Flowcy")}
    </button>
  );
}
export function Rooms() {
  const [rooms, set] =
      useState<{ id: string; role: string; title: string }[]>(),
    [error, fail] = useState("");
  useEffect(() => {
    void (async () => {
      const me = await device();
      const rows = await api<{ id: string; role: string }[]>("rooms", {
        device: me.device,
      });
      set(
        await Promise.all(
          rows.map(async (row) => {
            const room = new LiveRoom(row.id, me);
            try {
              if (await room.connect()) return { ...row, title: room.title };
            } finally {
              room.close();
            }
            return { ...row, title: t("Waiting for approval") };
          }),
        ),
      );
    })().catch((e) => fail(e.message));
  }, []);
  return (
    <div className="stack">
      <h2>{t("Shared drawings")}</h2>
      {error ? (
        <SignIn />
      ) : rooms?.length === 0 ? (
        <p>{t("Start a room from a drawing or open an invitation.")}</p>
      ) : (
        rooms?.map((r) => (
          <a key={r.id} href={"/r/room-" + r.id}>
            <Lock />
            {r.title} · {t(r.role)}
          </a>
        ))
      )}
    </div>
  );
}
export function RoomEntry({ invitation }: { invitation: string }) {
  const [active, set] = useState<LiveRoom>(),
    [error, fail] = useState(""),
    [msg, status] = useState("Checking invitation…"),
    [, tick] = useState(0);
  useEffect(() => {
    let room: LiveRoom | undefined,
      cancel = false,
      timer: number;
    void (async () => {
      const me = await device();
      const rid = invitation.startsWith("room-")
        ? invitation.slice(5)
        : (
            await api<{ room: string }>("join", {
              id: invitation,
              device: me.device,
            })
          ).room;
      if (cancel) return;
      room = new LiveRoom(rid, me);
      room.notify = () => {
        if (!cancel) {
          if (room?.error) fail(room.error);
          tick((n) => n + 1);
        }
      };
      while (!cancel) {
        if (await room.connect()) {
          if (!cancel) set(room);
          return;
        }
        status(
          t(
            "Waiting for the owner to approve this device. Your public key is ",
          ) + me.pub,
        );
        await new Promise<void>((r) => {
          timer = window.setTimeout(r, 2300);
        });
      }
    })().catch((e) => fail(e.message));
    return () => {
      cancel = true;
      clearTimeout(timer);
      room?.close();
    };
  }, [invitation]);
  if (active && !error)
    return (
      <Editor
        scene={active.scene}
        project={{
          id: active.room,
          rev: "",
          name: active.title,
          created: 0,
          modified: 0,
          labels: [],
          search: "",
        }}
        room={active}
        leave={() => {
          active.close();
          location.href = "/";
        }}
      />
    );
  return (
    <main className="empty join">
      <img src="/icon.png" alt="" />
      <h2>{t("Join a drawing")}</h2>
      <p>{t(error || msg)}</p>
      {error && <SignIn />}
      <a href="/">{t("Projects")}</a>
    </main>
  );
}
export function Share({
  room,
  scene,
  title,
}: {
  room?: LiveRoom;
  scene: () => Scene;
  title: string;
}) {
  const [link, set] = useState(""),
    [error, fail] = useState(""),
    [busy, status] = useState(false);
  async function run(task: () => Promise<void>) {
    status(true);
    fail("");
    try {
      await task();
    } catch (e) {
      fail(e instanceof Error ? e.message : String(e));
    } finally {
      status(false);
    }
  }
  return (
    <div className="stack">
      <Users size={32} />
      <h3>{t(room ? "Room members" : "Live collaboration")}</h3>
      {!room ? (
        <>
          <p>
            {t(
              "Share a separate, encrypted copy of this drawing. Your original stays in Projects.",
            )}
          </p>
          <button
            className="primary"
            disabled={busy}
            onClick={() =>
              run(async () => {
                const rid = await startRoom(title, scene());
                location.href = "/r/room-" + rid;
              })
            }
          >
            {t("Start Live Collaboration")}
          </button>
        </>
      ) : (
        <>
          <small>
            {t(room.status)} {t("· Revision")} {room.seq} · {t(room.state.role)}
          </small>
          {room.state.role === "owner" && (
            <>
              <button
                onClick={() =>
                  run(async () => {
                    const r = await room.call<{ id: string }>("invite");
                    set(location.origin + "/r/" + r.id);
                  })
                }
              >
                <Link2 />
                {t("Create invitation")}
              </button>
              {link && (
                <>
                  <input readOnly value={link} />
                  <small>{t("One device · expires in one hour")}</small>
                  <button onClick={() => navigator.clipboard.writeText(link)}>
                    {t("Copy Room Link")}
                  </button>
                  <button
                    onClick={() =>
                      run(async () => {
                        await room.call("revoke", {
                          id: link.split("/").pop(),
                        });
                        set("");
                      })
                    }
                  >
                    {t("Revoke")}
                  </button>
                </>
              )}
              {!!room.state.paused && (
                <button onClick={() => run(() => room.rotate())}>
                  {t("Finish replacing keys")}
                </button>
              )}
            </>
          )}
          {room.state.members.map((m) => (
            <div key={m.device}>
              <b>
                {m.user_id} · {t(m.role)}
              </b>
              <small>{m.pub}</small>
              {room.state.role === "owner" && m.role === "pending" && (
                <div className="flex">
                  {["editor", "viewer"].map((role) => (
                    <button
                      key={role}
                      onClick={() => {
                        if (
                          confirm(
                            t(
                              "Verify this key with the participant before approving: ",
                            ) + m.pub,
                          )
                        )
                          run(() => room.approve(m, role));
                      }}
                    >
                      {t("Approve")} {t(role)}
                    </button>
                  ))}
                </div>
              )}
              {room.state.role === "owner" && m.role !== "owner" && (
                <button
                  className="danger"
                  onClick={() => {
                    if (confirm(t("Remove device and replace the room key?")))
                      run(() => room.rotate(m.device));
                  }}
                >
                  {t("Remove")}
                </button>
              )}
            </div>
          ))}
          <button
            onClick={() =>
              run(async () => {
                await create(title + t(" copy"), scene());
                location.href = "/";
              })
            }
          >
            {t("Save Room as New Drawing")}
          </button>
        </>
      )}
      {busy && <div role="status">{t("Connecting…")}</div>}
      {error && (
        <>
          <p>{t(error)}</p>
          <SignIn />
        </>
      )}
    </div>
  );
}
