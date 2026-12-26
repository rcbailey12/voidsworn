---
name: domain-modeling
description: Use when settling Voidsworn terms, testing domain relationships or editing GLOSSARY.md.
---

# Domain Modeling

Use the single root `GLOSSARY.md` and `docs/agents/domain.md`. Test proposed terms against the code and
concrete cases. Capture settled terms in the glossary and keep decisions separate.

## During the session

### Challenge against the glossary

When the user uses a term that conflicts with the existing language in `GLOSSARY.md`, call it out immediately. "Your glossary defines 'cancellation' as X, but you seem to mean Y. Which is it?"

### Sharpen fuzzy language

When the user uses vague or overloaded terms, propose a precise canonical term. "You're saying 'account': do you mean the Customer or the User? Those are different things."

### Discuss concrete scenarios

When domain relationships are being discussed, stress-test them with specific scenarios. Invent scenarios that probe edge cases and force the user to be precise about the boundaries between concepts.

### Cross-reference with code

When the user states how something works, check whether the code agrees. If you find a contradiction, surface it: "Your code cancels entire Orders, but you just said partial cancellation is possible. Which is right?"

### Update GLOSSARY.md inline

When a term is resolved, update `GLOSSARY.md` right there. Don't batch these up: capture them as they happen. Use the format in [GLOSSARY-FORMAT.md](./GLOSSARY-FORMAT.md).

`GLOSSARY.md` should be totally devoid of implementation details. Do not treat `GLOSSARY.md` as a spec, a scratch pad, or a repository for implementation decisions. It is a glossary and nothing else.

### Record a decision

Keep one-off decisions in the issue body (RULEBOOK 2.15). Only Ryan rules. For a standing ruling,
propose the live RULEBOOK or playbook edit and `contrib/opus/findings/R<n>.md` in the same PR.
Include Ryan's words, the problem and the "landed in" path (R214). The Board merges.
