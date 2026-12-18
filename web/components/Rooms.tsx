import { t } from "../lib/i18n";
import { useState, useEffect, useRef } from "react";
import {
  Users,
  Link2,
  Lock,
  X,
  ArrowLeft,
  UserPlus,
  Copy,
  Check,
  CloudOff,
} from "lucide-react";
import {
  device,
  api,
  login,
  loginTo,
  LiveRoom,
  interrupted,
  HttpFailure,
  type Member,
} from "../lib/collaboration/client";
import { readCopy, vault } from "../lib/collaboration/storage";
import { unwrap, unseal } from "../lib/collaboration/crypto";
import Editor from "./Editor";
import { memberName } from "../lib/collaboration/members";

function invitationPath(text: string) {
  const url = URL.parse(text.trim());
  if (
    !url ||
    url.origin !== location.origin ||
    url.username ||
    url.password ||
    !/^\/r\/[\w-]{1,128}$/.test(url.pathname) ||
    url.pathname === "/r/room-"
  )
    return;
  return url.pathname;
}

type OpenRoom = { open: (path: string) => void };
export function JoinRoom({ account, open }: { account?: string } & OpenRoom) {
  const field = useRef<HTMLInputElement>(null);
  const [link, setLink] = useState("");
  const [pasteFailed, setPasteFailed] = useState(false);
  const path = invitationPath(link);
  const invalid = !!link && !path;
  return (
    <form
      className="joinRoom"
      onSubmit={(event) => {
        event.preventDefault();
        if (!path || account === undefined) return;
        if (account) open(path);
        else loginTo(path);
      }}
    >
      <div className="joinArt" aria-hidden="true">
        <svg viewBox="0 0 200 104" fill="currentColor">
          <circle
            cx="124"
            cy="61"
            r="28"
            fill="#ff9f2138"
            stroke="#f4931a"
            strokeWidth="2.5"
          />
          <g transform="rotate(-9 80 46)" stroke="currentColor">
            <rect
              x="44"
              y="20"
              width="72"
              height="52"
              rx="12"
              fillOpacity=".2"
              strokeWidth="2.5"
            />
            <path d="M38 14h84v64H38z" fill="none" strokeDasharray="4 3" />
            <g fill="var(--paper)" strokeWidth="1.5">
              <circle cx="38" cy="14" r="3.5" />
              <circle cx="122" cy="14" r="3.5" />
              <circle cx="38" cy="78" r="3.5" />
              <circle cx="122" cy="78" r="3.5" />
            </g>
          </g>
          <path d="M41 68 16 77l9 4-8 10 5 4 8-11 6 8z" />
          <path d="M151 62l26 11-10 3 8 11-5 4-8-12-6 9z" fill="#f4931a" />
        </svg>
      </div>
      <h3>{t("Join a shared drawing")}</h3>
      <p>{t("Paste the invitation link from the room owner.")}</p>
      <label htmlFor="roomLink">{t("Invitation link")}</label>
      <div className="roomLink">
        <Link2 />
        <input
          id="roomLink"
          ref={field}
          type="url"
          required
          autoComplete="off"
          placeholder={location.origin + "/r/…"}
          value={link}
          aria-invalid={invalid}
          aria-describedby="roomLinkHint"
          onChange={(event) => {
            setPasteFailed(false);
            setLink(event.target.value);
          }}
        />
        {link ? (
          <button
            type="button"
            aria-label={t("Clear link")}
            onClick={() => {
              setLink("");
              field.current?.focus();
            }}
          >
            <X />
          </button>
        ) : (
          navigator.clipboard?.readText && (
            <button
              type="button"
              onClick={async () => {
                try {
                  setLink((await navigator.clipboard.readText()).trim());
                  setPasteFailed(false);
                } catch {
                  setPasteFailed(true);
                }
                field.current?.focus();
              }}
            >
              {t("Paste")}
            </button>
          )
        )}
      </div>
      <small id="roomLinkHint" role="status">
        {invalid
          ? t("Enter a FlowcyDraw invitation URL.")
          : pasteFailed
            ? t("Paste the link directly into the field.")
            : ""}
      </small>
      <button className="primary" disabled={!path || account === undefined}>
        {t(account === "" ? "Sign In to Join" : "Join Room")}
      </button>
      <small className="roomPrivacy">
        <Lock /> {t("The owner approves each new device.")}
      </small>
    </form>
  );
}

function SignIn() {
  return (
    <button className="primary" onClick={login}>
      {t("Sign in with Flowcy")}
    </button>
  );
}
type RoomRow = { id: string; role: string; title: string };
type RoomIndex = {
  id: string;
  role: string;
  epoch: number;
  title: string | null;
  owner: string | null;
  envelope: string | null;
};
export function Rooms({ open }: OpenRoom) {
  const [rooms, set] = useState<RoomRow[]>(),
    [error, fail] = useState("");
  useEffect(() => {
    let cancelled = false;
    async function list() {
      const me = await device();
      try {
        const rows = await api<RoomIndex[]>("rooms", {
          device: me.device,
        });
        // The index contains enough information to read the title. Open the
        // history and download the drawing only when the user selects it.
        const items = await Promise.all(
          rows.map(async ({ id, role, epoch, owner, envelope, title }) => {
            if (role === "pending")
              return { id, role, title: t("Waiting for approval") };
            const prefix = id + "/" + epoch + "/";
            try {
              if (envelope && owner && title) {
                const key = await unwrap(me.keys, envelope, prefix + "key/" + me.device, owner);
                return { id, role, title: await unseal<string>(key, prefix + "title", title) };
              }
            } catch {
              // One unreadable entry must not hide other drawings.
            }
            return { id, role, title: t("Drawing unavailable") };
          }),
        );
        if (!cancelled) set(items);
      } catch (e) {
        if (!interrupted(e)) throw e;
        const items: RoomRow[] = [];
        for (const [owner, room] of await (
          await vault()
        ).getAllKeys("copies")) {
          if (owner !== me.device) continue;
          const copy = await readCopy(me, room);
          if (copy)
            items.push({ id: room, title: copy.title, role: copy.role });
        }
        if (!cancelled) set(items);
      }
    }
    const refresh = () =>
      void list()
        .then(() => fail(""))
        .catch((e) => fail(e.message));
    refresh();
    window.addEventListener("online", refresh);
    return () => {
      cancelled = true;
      window.removeEventListener("online", refresh);
    };
  }, []);
  return (
    <div className="stack">
      <h2>{t("Shared drawings")}</h2>
      {error ? (
        error === "Sign in to Flowcy" ? (
          <SignIn />
        ) : (
          <p>{t(error)}</p>
        )
      ) : rooms?.length === 0 ? (
        <p>{t("Start a room from a drawing or open an invitation.")}</p>
      ) : (
        rooms?.map((r) => (
          <button key={r.id} onClick={() => open("/r/room-" + r.id)}>
            <Lock />
            {r.title} · {t(r.role)}
          </button>
        ))
      )}
    </div>
  );
}
export function RoomEntry({
  invitation,
  leave,
}: {
  invitation: string;
  leave: () => void;
}) {
  const [active, set] = useState<LiveRoom>(),
    [error, fail] = useState(""),
    [key, pending] = useState(""),
    [status, update] = useState("Checking invitation…");
  useEffect(() => {
    let room: LiveRoom | undefined,
      cancel = false,
      timer: number;
    async function enter() {
      try {
        if (!room) {
          const me = await device();
          if (cancel) return;
          const rid = invitation.startsWith("room-")
            ? invitation.slice(5)
            : (
                await api<{ room: string }>("join", {
                  id: invitation,
                  device: me.device,
                })
              ).room;
          if (cancel) return;
          // Reopening works after the one-time invitation has expired.
          history.replaceState(null, "", "/r/room-" + rid);
          room = new LiveRoom(rid, me);
        }
        const approved = await room.connect();
        if (cancel) return;
        if (approved) {
          set(room);
          return;
        }
        update("Waiting for the owner to approve this device.");
        pending(room.me.pub);
      } catch (e) {
        if (cancel) return;
        if (!interrupted(e)) {
          fail(
            e instanceof HttpFailure
              ? e.message
              : String(e instanceof Error ? e.message : e),
          );
          return;
        }
        update("Reconnecting…");
      }
      timer = window.setTimeout(enter, 1200);
    }
    void enter();
    return () => {
      cancel = true;
      clearTimeout(timer);
      room?.close();
    };
  }, [invitation]);
  if (active)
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
        leave={leave}
      />
    );
  return (
    <main className="empty join">
      <img src="/icon.png" alt="" />
      <h2>{t("Join a drawing")}</h2>
      <p role="status">{t(error || status)}</p>
      {key && !error && (
        <div className="deviceKey">
          <b>{t("Your public key")}</b>
          <code>{key}</code>
        </div>
      )}
      {error === "Sign in to Flowcy" && <SignIn />}
      <button onClick={leave}>
        <ArrowLeft size={17} />
        {t("Projects")}
      </button>
    </main>
  );
}
export function SharingControls({
  room,
  open,
  close,
  autoInvite,
}: {
  room: LiveRoom;
  open: boolean;
  close: () => void;
  autoInvite: boolean;
}) {
  const link = room.invitation && location.origin + "/r/" + room.invitation;
  const [error, fail] = useState(""),
    [copied, copy] = useState(false),
    [busy, status] = useState(false);
  const invited = useRef(false);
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
  const invite = () =>
    run(async () => {
      const r = await room.call<{ id: string }>("invite");
      copy(false);
      room.invitation = r.id;
    });
  useEffect(() => {
    if (autoInvite && !invited.current) {
      invited.current = true;
      void invite();
    }
  }, [autoInvite]);
  useEffect(() => {
    if (!open) return;
    const dismiss = (e: KeyboardEvent) => {
      if (e.key === "Escape") close();
    };
    document.addEventListener("keydown", dismiss);
    return () => document.removeEventListener("keydown", dismiss);
  }, [open, close]);
  const owner = room.state.role === "owner";
  const pending = owner && room.state.members.find((m) => m.role === "pending");
  const active = room.state.members.filter((m) => m.role !== "pending");
  function approve(member: Member, role: string) {
    if (
      confirm(
        t("Verify this key with the participant before approving: ") +
          member.pub,
      )
    )
      void run(() => room.approve(member, role));
  }
  return (
    <>
      {pending && !room.offline && !room.state.paused && (
        <section className="joinRequest" aria-live="polite">
          <div className="requestName">
            <UserPlus />
            <b>{memberName(pending)}</b>
            {t("wants to join")}
          </div>
          <div className="requestActions">
            <button
              className="primary"
              disabled={busy}
              onClick={() => approve(pending, "editor")}
            >
              {t("Approve")} {t("editor")}
            </button>
            <button disabled={busy} onClick={() => approve(pending, "viewer")}>
              {t("Approve")} {t("viewer")}
            </button>
            <button
              className="danger"
              disabled={busy}
              onClick={() => {
                if (confirm(t("Decline this request?")))
                  void run(() => room.decline(pending));
              }}
            >
              {t("Decline")}
            </button>
          </div>
        </section>
      )}
      {open && (
        <aside className="sharing stack" aria-label={t("Room members")}>
          <header>
            <Users />
            <b>{t("Room members")}</b>
            <button aria-label={t("Close")} onClick={close}>
              <X />
            </button>
          </header>
          {room.offline ? (
            <p>
              <CloudOff size={16} /> {t("Offline · Saved on this device")}
            </p>
          ) : (
            <>
              {owner &&
                (room.state.paused ? (
                  <button
                    className="primary"
                    disabled={busy}
                    onClick={() => run(() => room.rotate())}
                  >
                    {t("Finish replacing keys")}
                  </button>
                ) : link ? (
                  <>
                    <input
                      readOnly
                      aria-label={t("Invitation link")}
                      value={link}
                      onFocus={(event) => event.target.select()}
                    />
                    <small>{t("One device · expires in one hour")}</small>
                    <div className="requestActions">
                      <button
                        className="primary"
                        disabled={busy}
                        onClick={() =>
                          run(async () => {
                            await navigator.clipboard.writeText(link);
                            copy(true);
                          })
                        }
                      >
                        {copied ? <Check /> : <Copy />}
                        {t(copied ? "Copied" : "Copy Room Link")}
                      </button>
                      <button
                        disabled={busy}
                        onClick={() =>
                          run(async () => {
                            await room.call("revoke", { id: room.invitation });
                            room.invitation = undefined;
                          })
                        }
                      >
                        {t("Revoke")}
                      </button>
                    </div>
                    <button disabled={busy} onClick={invite}>
                      <Link2 />
                      {t("Create another invitation")}
                    </button>
                  </>
                ) : (
                  <button className="primary" disabled={busy} onClick={invite}>
                    <Link2 />
                    {t("Create invitation")}
                  </button>
                ))}
              {active.map((m) => (
                <div key={m.device} className="member">
                  <div>
                    <b>{memberName(m)}</b>
                    <small>{t(m.role)}</small>
                  </div>
                  {owner && m.role !== "owner" && (
                    <button
                      className="danger"
                      disabled={busy}
                      onClick={() => {
                        if (
                          confirm(t("Remove device and replace the room key?"))
                        )
                          void run(() => room.rotate(m.device));
                      }}
                    >
                      {t("Remove")}
                    </button>
                  )}
                </div>
              ))}
            </>
          )}
        </aside>
      )}
      {busy && (
        <div role="status" className="liveNotice">
          {t("Connecting…")}
        </div>
      )}
      {error && (
        <div role="alert" className="liveNotice">
          {t(error)} <button onClick={() => fail("")}>{t("Close")}</button>
        </div>
      )}
    </>
  );
}
