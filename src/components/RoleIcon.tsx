"use client";

import React from "react";
import { getCountryCode } from "@/lib/analytics";
import type { Role } from "@/lib/types";

export const RoleIcon = React.memo(function RoleIcon({ role }: { role: Role }) {
  if (role === "BAT") {
    return (
      <svg className="role-svg" viewBox="0 0 20 20" width="14" height="14" aria-hidden="true">
        <path d="M13.5 2.5l4 4-7.8 7.8-4-4L13.5 2.5zM5.2 11.8l3 3-3.7 3.2-2-2 2.7-4.2z" fill="currentColor" />
      </svg>
    );
  }
  if (role === "BOWL") {
    return (
      <svg className="role-svg" viewBox="0 0 20 20" width="14" height="14" aria-hidden="true">
        <circle cx="10" cy="10" r="7" fill="none" stroke="currentColor" strokeWidth="2" />
        <path d="M5 7c3.5 1 6.5 4 7.5 7.5M7.5 5c1 3.5 4 6.5 7.5 7.5" fill="none" stroke="currentColor" strokeWidth="1.4" />
      </svg>
    );
  }
  if (role === "WK") {
    return (
      <svg className="role-svg" viewBox="0 0 20 20" width="14" height="14" aria-hidden="true">
        <path d="M5 17V9a2 2 0 014 0v2h2V6a2 2 0 014 0v6a5 5 0 01-10 5z" fill="currentColor" />
      </svg>
    );
  }
  return (
    <svg className="role-svg" viewBox="0 0 20 20" width="14" height="14" aria-hidden="true">
      <path d="M10 2l2.3 5.2L18 8l-4.2 3.8L15 17.5 10 14.5 5 17.5l1.2-5.7L2 8l5.7-.8L10 2z" fill="currentColor" />
    </svg>
  );
});

export const CountryPill = React.memo(function CountryPill({
  nationality,
  overseas,
}: {
  nationality?: string | null;
  overseas?: boolean;
}) {
  const code = getCountryCode(nationality, overseas);
  return (
    <span className={`country-pill ${overseas ? "is-os" : ""}`} title={nationality || code}>
      {code}
    </span>
  );
});
