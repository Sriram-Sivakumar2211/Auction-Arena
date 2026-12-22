import assert from "node:assert/strict";
import { test } from "node:test";
import {
  formatMoney,
  validateChatText,
  validateDisplayName,
  validateRoomName,
  escapeCsvCell,
} from "./format";
import { buildSquadsCsv, computeSquadNeeds } from "./analytics";
import type { RoomRulesView, TeamView } from "./types";

test("formatMoney boundaries match lakh and crore rules", () => {
  assert.equal(formatMoney(0), "₹0 L");
  assert.equal(formatMoney(85), "₹85 L");
  assert.equal(formatMoney(99), "₹99 L");
  assert.equal(formatMoney(100), "₹1 Cr");
  assert.equal(formatMoney(101), "₹1.01 Cr");
  assert.equal(formatMoney(125), "₹1.25 Cr");
  assert.equal(formatMoney(1000), "₹10 Cr");
  assert.equal(formatMoney(2050), "₹20.5 Cr");
  assert.equal(formatMoney(12000), "₹120 Cr");
  assert.equal(formatMoney(-150), "-₹1.5 Cr");
});

test("validateDisplayName blocks empty, short, reserved, impersonation, and profanity", () => {
  assert.ok(validateDisplayName(""));
  assert.ok(validateDisplayName("A"));
  assert.ok(validateDisplayName("A".repeat(21)));
  assert.ok(validateDisplayName("Host"));
  assert.ok(validateDisplayName("Host Mike"));
  assert.ok(validateDisplayName("System Admin"));
  assert.ok(validateDisplayName("shituser"));
  assert.ok(validateDisplayName("bad<script>"));
  assert.equal(validateDisplayName("Sriram"), null);
  assert.equal(validateDisplayName("MS_Dhoni 07"), null);
  assert.equal(validateDisplayName("R. Ashwin"), null);
});

test("validateRoomName and validateChatText enforce lengths and profanity", () => {
  assert.ok(validateRoomName("Hi"));
  assert.ok(validateRoomName("A".repeat(31)));
  assert.ok(validateRoomName("Fuck league"));
  assert.equal(validateRoomName("Weekend IPL Auction"), null);

  assert.ok(validateChatText("   "));
  assert.ok(validateChatText("x".repeat(201)));
  assert.ok(validateChatText("you asshole"));
  assert.equal(validateChatText("Great bid on Bumrah!"), null);
});

test("computeSquadNeeds computes reserve, max safe bid, and warnings", () => {
  const rules: RoomRulesView = {
    purse: 12000,
    minSquad: 18,
    maxSquad: 25,
    maxOverseas: 8,
    retentions: 0,
    minBase: 30,
    timer: 15000,
    extend: 5000,
    increments: { under100: 5, under200: 10, under500: 20, over500: 25 },
    isCustom: true,
    label: "Custom rules",
  };
  const team: TeamView = {
    id: "CSK",
    purse: 5000,
    taken: true,
    isMine: true,
    squad: [
      { id: 1, name: "Batter A", role: "BAT", overseas: false, base: 100, rating: 75, price: 500 },
      { id: 2, name: "Batter B", role: "BAT", overseas: true, base: 100, rating: 70, price: 400 },
    ],
  };

  const needs = computeSquadNeeds(team, rules);
  assert.equal(needs.total, 2);
  assert.equal(needs.overseas, 1);
  assert.equal(needs.overseasLeft, 7);
  // 18 - 2 = 16 missing -> reserve = 480; after buying 1 -> 15 * 30 = 450 -> max safe bid 4550
  assert.equal(needs.minReserve, 480);
  assert.equal(needs.maxAffordableBid, 4550);
  assert.ok(needs.warnings.some((w) => w.includes("Missing wicketkeeper")));
  assert.ok(needs.warnings.some((w) => w.includes("Thin bowling")));
  assert.ok(needs.warnings.some((w) => w.includes("Need 16 more")));
});

test("escapeCsvCell and buildSquadsCsv quote special characters and format money", () => {
  assert.equal(escapeCsvCell('A, "B"'), '"A, ""B"""');
  const teams: TeamView[] = [
    {
      id: "MI",
      purse: 900,
      taken: true,
      isMine: true,
      ownerName: "Player, One",
      squad: [
        {
          id: 10,
          name: "Test Player",
          role: "AR",
          overseas: false,
          nationality: "India",
          base: 100,
          rating: 80,
          price: 1250,
          isRetained: true,
        },
      ],
    },
  ];
  const csv = buildSquadsCsv(teams, "123456");
  const lines = csv.split("\n");
  assert.equal(lines.length, 2);
  assert.ok(lines[1].includes('"Player, One"'));
  assert.ok(lines[1].includes("₹12.5 Cr"));
  assert.ok(lines[1].includes(",true,1250,"));
});
