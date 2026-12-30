import { describe, expect, it } from "vitest";
import {
  NEW_POLICY,
  fromPolicyDraft,
  setPolicyIdentityGate,
  toPolicyDraft,
} from "./authentication-page.types";

describe("authentication policy identity gate draft", () => {
  it("clears both allowlists when switching to public", () => {
    const draft = toPolicyDraft({
      ...NEW_POLICY,
      identityGate: "email-allowlist",
      allowedEmails: ["princekfrancis@gmail.com"],
    });

    setPolicyIdentityGate(draft, "public");

    expect(fromPolicyDraft(draft)).toMatchObject({
      identityGate: "public",
      allowedEmails: [],
      allowedEmailDomains: [],
    });
  });

  it("clears domains when switching to an email allowlist", () => {
    const draft = toPolicyDraft({
      ...NEW_POLICY,
      identityGate: "domain-allowlist",
      allowedEmailDomains: ["example.com"],
    });

    setPolicyIdentityGate(draft, "email-allowlist");

    expect(draft.allowedEmailDomains).toEqual([]);
    expect(draft.domainsText).toBe("");
  });

  it("clears emails when switching to a domain allowlist", () => {
    const draft = toPolicyDraft({
      ...NEW_POLICY,
      identityGate: "email-allowlist",
      allowedEmails: ["princekfrancis@gmail.com"],
    });

    setPolicyIdentityGate(draft, "domain-allowlist");

    expect(draft.allowedEmails).toEqual([]);
    expect(draft.emailsText).toBe("");
  });
});
