"use client";

import React from "react";

interface ErrorBoundaryState {
  hasError: boolean;
  message: string;
}

export class ErrorBoundary extends React.Component<
  { children: React.ReactNode },
  ErrorBoundaryState
> {
  constructor(props: { children: React.ReactNode }) {
    super(props);
    this.state = { hasError: false, message: "" };
  }

  static getDerivedStateFromError(error: Error): ErrorBoundaryState {
    return {
      hasError: true,
      message: error?.message || "Unexpected rendering error.",
    };
  }

  componentDidCatch(error: Error) {
    console.error("[Auction Arena] UI ErrorBoundary caught:", error);
  }

  render() {
    if (this.state.hasError) {
      return (
        <main className="lobby">
          <div className="rules-box" role="alert">
            <div className="kicker">Something went wrong</div>
            <h1 style={{ fontFamily: "var(--display)", fontSize: 42, margin: "6px 0 8px" }}>
              Display interrupted
            </h1>
            <p style={{ color: "var(--muted)", marginTop: 0 }}>{this.state.message}</p>
            <button
              type="button"
              className="btn-primary"
              onClick={() => {
                this.setState({ hasError: false, message: "" });
                window.location.reload();
              }}
            >
              Reload Auction Arena
            </button>
          </div>
        </main>
      );
    }
    return this.props.children;
  }
}
