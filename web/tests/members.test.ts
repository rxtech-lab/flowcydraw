import assert from "node:assert/strict";
import { test } from "node:test";
import {
  memberColor,
  memberName,
  participants,
  pointerColor,
} from "../lib/collaboration/members";

test("room avatars represent approved accounts even without cursor activity", () => {
  const mac = {
    device: "mac",
    pub: "",
    user_id: "account-1",
    name: "Mia",
    role: "owner",
  };
  const browser = { ...mac, device: "browser", role: "editor" };
  const guest = { ...mac, device: "guest", user_id: "account-2", role: "pending" };
  assert.deepEqual(participants([mac, browser, guest]), [mac]);
  assert.equal(memberName(mac), "Mia");
  assert.equal(memberColor(mac), memberColor(browser));
  assert.equal(memberName({ ...mac, name: mac.user_id }), "Member");
  assert.equal(memberName({ ...mac, name: undefined }), "Member");
});

test("cursor contrast follows the receiving canvas and theme", () => {
  const base = "#ae3831";
  const matching = new Uint8ClampedArray([174, 56, 49, 255]);
  const paper = new Uint8ClampedArray([255, 255, 255, 255]);
  assert.equal(pointerColor(base, matching, false), "#fff");
  assert.equal(pointerColor(base, paper, false), base);
  assert.equal(pointerColor("#000000", paper, true), "#fff");
});
