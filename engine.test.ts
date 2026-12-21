import test from "node:test";
import assert from "node:assert";
import { newRoom, placeBid, closeLot, nextBid } from "./engine";
test("bid, reject stale bid, sell, deduct purse", () => {
  const r = newRoom("1", "h"); r.status = "live"; r.endsAt = 10000;
  const base = nextBid(r);
  assert.equal(placeBid(r, "CSK", base, 0), null);
  assert.ok(placeBid(r, "MI", base, 0));
  closeLot(r, 0);
  assert.equal(r.teams[0].purse, 12000 - base);
});
