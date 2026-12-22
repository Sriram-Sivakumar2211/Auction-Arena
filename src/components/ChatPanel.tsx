"use client";

import React, { useEffect, useRef, useState } from "react";
import type { ChatMessage } from "@/lib/types";
import { validateChatText } from "@/lib/format";

const REACTIONS = ["CLAP", "FIRE", "WOW", "STEAL"] as const;
const REACTION_SYMBOLS: Record<(typeof REACTIONS)[number], string> = {
  CLAP: "👏",
  FIRE: "🔥",
  WOW: "😮",
  STEAL: "💎",
};

interface ChatPanelProps {
  messages: ChatMessage[];
  onSend: (text: string) => Promise<string | null>;
  onReact: (reaction: string) => void;
  disabled?: boolean;
  myUserId?: string | null;
  showReactions?: boolean;
}

export function ChatPanel({
  messages,
  onSend,
  onReact,
  disabled,
  myUserId,
  showReactions = true,
}: ChatPanelProps) {
  const [draft, setDraft] = useState("");
  const [sending, setSending] = useState(false);
  const [err, setErr] = useState("");
  const listRef = useRef<HTMLDivElement | null>(null);
  const stickToBottomRef = useRef(true);

  const handleScroll = () => {
    const el = listRef.current;
    if (!el) return;
    const distance = el.scrollHeight - el.scrollTop - el.clientHeight;
    stickToBottomRef.current = distance < 48;
  };

  useEffect(() => {
    const el = listRef.current;
    if (el && stickToBottomRef.current) {
      el.scrollTop = el.scrollHeight;
    }
  }, [messages.length, messages[messages.length - 1]?.text]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const validationErr = validateChatText(draft);
    if (validationErr) {
      setErr(validationErr);
      return;
    }
    setErr("");
    setSending(true);
    try {
      const serverErr = await onSend(draft.trim());
      if (serverErr) {
        setErr(serverErr);
      } else {
        setDraft("");
        stickToBottomRef.current = true;
      }
    } finally {
      setSending(false);
    }
  };

  return (
    <div className="chat-panel" aria-label="Room chat">
      <div className="chat-list" ref={listRef} onScroll={handleScroll} role="log" aria-live="polite">
        {messages.filter((m) => !(m.kind === "system" && m.messageType === "bid")).length === 0 ? (
          <p className="empty-note">No messages yet. Say hello to the room.</p>
        ) : (
          messages
            .filter((m) => !(m.kind === "system" && m.messageType === "bid"))
            .map((m) => {
            const isSystem = m.kind === "system";
            const isMine = !isSystem && m.userId && m.userId === myUserId;
            return (
              <div
                key={m.id}
                className={`chat-row ${isSystem ? "is-sys" : ""} ${isMine ? "is-mine" : ""}`}
              >
                {isSystem ? (
                  <span className={`chat-sys-text is-${m.messageType}`}>{m.text}</span>
                ) : (
                  <>
                    <div className="chat-meta">
                      <span className="chat-sender">{m.senderName}</span>
                      <span className="chat-time num">
                        {new Date(m.createdAt).toLocaleTimeString([], {
                          hour: "2-digit",
                          minute: "2-digit",
                        })}
                      </span>
                    </div>
                    <div className="chat-text">{m.text}</div>
                  </>
                )}
              </div>
            );
          })
        )}
      </div>

      {showReactions && (
        <div className="reaction-bar" role="group" aria-label="Quick reactions">
          {REACTIONS.map((key) => (
            <button
              key={key}
              type="button"
              className="reaction-btn"
              onClick={() => onReact(REACTION_SYMBOLS[key])}
              disabled={disabled}
              aria-label={`React ${key.toLowerCase()}`}
            >
              <span aria-hidden="true">{REACTION_SYMBOLS[key]}</span>
            </button>
          ))}
        </div>
      )}

      <form className="chat-form" onSubmit={(e) => void handleSubmit(e)}>
        <input
          type="text"
          maxLength={200}
          placeholder="Message room..."
          aria-label="Chat message"
          value={draft}
          onChange={(e) => setDraft(e.target.value)}
          disabled={disabled || sending}
        />
        <button type="submit" disabled={disabled || sending || !draft.trim()}>
          Send
        </button>
      </form>
      {err && (
        <div className="chat-err" role="alert">
          {err}
        </div>
      )}
    </div>
  );
}
