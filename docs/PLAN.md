# WhatsApp AI Receptionist: MVP scope, data model, and step 3 (terminal agent)

## Context
Mazine is building a WhatsApp AI receptionist for small appointment businesses in Morocco, and learning TypeScript along the way. The project folder is empty. We agreed to:
- **Business type: general, not decided yet.** The core model is "a business with services, staff (stylist, instructor, practitioner) and time slots", and it contains nothing specific to one industry. Anything vertical-specific (driving-school packages and exam dates, a salon's multi-service visits) stays out until a pilot is chosen.
  - *Challenge, accepted with two limits:* (1) the seed data and the system prompt still need **one concrete example business**, because you can't test "a generic business". We use a fictional one and can swap it later. (2) **The vertical must be chosen before step 4 (evals)**, because evals need realistic customer messages from a real domain. Meanwhile, talking to 2–3 owners (salon, driving school) is worth more than any code.
- **Tenancy:** one business, but every table has a `business_id`.
- **Handoff alert:** a WhatsApp message to the owner (added in step 5; the terminal version just prints it).
- **Database:** Supabase Postgres from day one.

Working style: small pieces, explain each new concept, Mazine runs each piece, and we commit after each one.

## MVP scope (what "version 1" means)
**In:** FAQ answers from the business config. Check availability, book, cancel and reschedule against our own calendar. Confirm before booking. Handoff to a human that stops the bot. 24h reminders. French, Arabic and Darija.
**Out for now:** multi-business signup, payments, a Google Calendar sync, staff-specific hours, a real queue (Redis/BullMQ), Sentry. Add them only when the pilot needs them.

**Stack changes I'd suggest (to keep it simple):**
- Skip an ORM at first. Write `schema.sql` by hand, run it in the Supabase SQL editor, and query with the small `postgres` npm package. That way you see real SQL. We can add Drizzle later if it starts to hurt.
- Simplify appointment states: `confirmed → attended / no_show / cancelled`. "Proposed" only exists in the chat, so it doesn't need a table row. "Reminded" becomes a timestamp column, because an appointment can be both confirmed and reminded at once. A "rescheduled" appointment is a cancelled one plus a new one linked to it.
- The dashboard (Next.js) waits until step 7. Hono comes in step 5.

## Data model (8 tables): what each one is for
1. **businesses**: the salon itself. `id, name, timezone ('Africa/Casablanca'), owner_phone, opening_hours (jsonb, e.g. {"mon":[["09:00","19:00"]]}), faq (text), created_at`. Hours are stored as JSON because they're read as one block and rarely queried.
2. **services**: what can be booked. `id, business_id, name, duration_minutes, price_mad, active`. The AI quotes prices **only** from here.
3. **staff**: who does the work (stylist, instructor). `id, business_id, name, active`. Two stylists can work at the same time, so "no double booking" means "no double booking **per staff member**".
4. **customers**: one row per phone number. `id, business_id, phone, name (nullable), preferred_language, created_at`, with `UNIQUE(business_id, phone)`. We only store the minimum (privacy).
5. **appointments**: the calendar, and the source of truth. `id, business_id, customer_id, service_id, staff_id, starts_at, ends_at (timestamptz), status, rescheduled_from_id, reminder_sent_at, created_at`.
   - **No double booking at the database level:** a Postgres *exclusion constraint* (needs the `btree_gist` extension) that rejects two `confirmed` appointments for the same `staff_id` whose time ranges overlap. Even if the AI or a retried webhook tries twice, Postgres refuses the second one.
6. **conversations**: one thread per customer. `id, business_id, customer_id, mode ('bot' | 'human'), handoff_reason, last_customer_message_at`. `mode = 'human'` is the takeover switch. `last_customer_message_at` tells us whether we're still inside WhatsApp's 24-hour window.
7. **messages**: every message in and out. `id, conversation_id, direction ('in'|'out'), sender ('customer'|'ai'|'owner'), body, whatsapp_message_id (UNIQUE, nullable), created_at`. The unique WhatsApp ID gives us **dedupe**: a retried webhook fails to insert the same message twice, so we skip it.
8. **agent_events**: the log of what the AI did. `id, conversation_id, kind ('tool_call'|'tool_result'|'guardrail'|'error'), tool_name, data (jsonb), created_at`. We use it for debugging, evals, and reading pilot conversations.

All times are stored as `timestamptz` (UTC) and converted to Casablanca time for display. Morocco changes its clock around Ramadan, so we never do timezone math by hand.

## Open questions, settled
- **Meta direct vs a provider:** use the Meta Cloud API directly in step 5. It comes with a free test number and needs no middleman. We'll check Meta's current template pricing then.
- **Confirm before booking:** for now, a rule in the system prompt: "summarize service, date, time and price, ask 'shall I book it?', and only call `book_appointment` after a clear yes". Evals check that the rule holds. If the evals catch the model booking without a yes, we add a hard check in code.

## Step 3: terminal agent, in small pieces (commit after each)
1. **Project setup:** `git init`, `npm init`, TypeScript and `tsx` (runs .ts files directly), `.gitignore`, and a `.env` with `ANTHROPIC_API_KEY` and `DATABASE_URL`. A hello-world script.
2. **Schema + seed:** `db/schema.sql` (the 8 tables) run in Supabase, plus `db/seed.ts` that creates one fictional example business (2 staff, 4 services, hours, an FAQ, a few existing appointments). It's a swappable example, not a commitment to that industry.
3. **First Claude call:** send one message, print the reply. *Concept: messages API, the system prompt.*
4. **Chat loop:** a readline loop in the terminal that keeps history in memory. The terminal pretends to be a phone number (`--phone +2126...`).
5. **First tool, `get_business_info`:** *Concept: tool use.* The model asks for a tool, our code runs it, we send back the result, and we loop until the model gives a text reply.
6. **`check_availability(service, date)`:** builds free slots from opening hours, service length, and existing appointments for each staff member.
7. **`book_appointment`, `cancel_appointment`, `reschedule_appointment`:** write to the database. We test the exclusion constraint by booking the same slot twice.
8. **`handoff_to_human(reason)`:** sets `conversations.mode = 'human'` and prints `[OWNER ALERT] ...`. The bot stays silent while in human mode.
9. **Persist everything:** save each message to `messages` and each tool call to `agent_events`.

Likely files: `src/agent.ts` (the loop), `src/tools.ts` (tool definitions and code), `src/prompt.ts` (system prompt), `src/db.ts` (connection), `src/cli.ts` (terminal entry point), `db/schema.sql`, `db/seed.ts`.
Model: the latest Sonnet by default (good at tool use, cheaper). We'll check the current model ID in the Claude API reference when we write the code.

## Verification (end of step 3)
- `npx tsx src/cli.ts` and chat in French, Arabic and Darija: ask prices and hours, book a slot (it must ask for confirmation first), reschedule, cancel, and ask something off-topic or medical (it must refuse or hand off).
- Check the rows in the Supabase table editor: the appointment exists, and messages and agent_events are logged.
- Run the seed, then try to book an already-taken slot directly in SQL. Postgres must reject it.
- After handoff, new messages get no AI reply.
