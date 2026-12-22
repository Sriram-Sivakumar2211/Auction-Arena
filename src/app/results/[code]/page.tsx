"use client";

import React, { useEffect, useState } from "react";
import Link from "next/link";
import { useParams } from "next/navigation";
import { ensureSignedIn, getPublicResults } from "@/lib/auction-api";
import { ResultsView } from "@/components/ResultsView";
import type { PublicResultsPayload } from "@/lib/types";

export default function ShareableResultsPage() {
  const params = useParams<{ code: string }>();
  const code = String(params?.code || "");
  const [payload, setPayload] = useState<PublicResultsPayload | null>(null);
  const [loading, setLoading] = useState(true);
  const [err, setErr] = useState("");

  useEffect(() => {
    let mounted = true;
    (async () => {
      try {
        await ensureSignedIn();
        const res = await getPublicResults(code);
        if (!mounted) return;
        if (res.error) setErr(res.error);
        else setPayload(res);
      } catch (e) {
        if (!mounted) return;
        setErr(e instanceof Error ? e.message : "Could not load results.");
      } finally {
        if (mounted) setLoading(false);
      }
    })();
    return () => {
      mounted = false;
    };
  }, [code]);

  return (
    <>
      <header className="topbar">
        <Link href="/" className="brand" style={{ textDecoration: "none" }}>
          <span className="brand-bar" aria-hidden="true" />
          <span className="brand-name">Auction Arena</span>
        </Link>
        <div className="topbar-right">
          <span className="room-chip num">RESULTS {code}</span>
        </div>
      </header>
      <main>
        {loading && (
          <div className="lobby">
            <div className="skeleton-line" />
            <div className="skeleton-line short" />
          </div>
        )}
        {!loading && err && (
          <div className="lobby">
            <div className="rules-box" role="alert">
              <div className="kicker">Results unavailable</div>
              <p>{err}</p>
              <Link href="/">
                <button type="button" className="btn-primary">
                  Back to Auction Arena
                </button>
              </Link>
            </div>
          </div>
        )}
        {!loading && payload && (
          <ResultsView
            code={payload.code || code}
            roomName={payload.roomName || `Room ${code}`}
            modeLabel={
              payload.mode === "replay_2027" ? "IPL 2027 Pre-Auction" : "Mega Auction"
            }
            rules={payload.rules}
            results={payload.results || []}
            unclaimedResults={payload.unclaimedResults || []}
            awards={payload.awards || []}
            teams={payload.teams || []}
            salesLog={payload.salesLog || []}
          />
        )}
      </main>
    </>
  );
}
