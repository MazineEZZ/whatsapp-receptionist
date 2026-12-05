# WhatsApp AI Receptionist: MVP scope, data model, and step 3 (terminal agent)

## Context
Mazine is building a WhatsApp AI receptionist for **medical clinics in Morocco**, and learning TypeScript along the way. We agreed to:
- **Business type: a medical clinic** (decided 2026-12-05). The core model stays simple: "a business with services, staff (doctors) and time slots". No real pilot clinic is chosen yet, so the seed data uses a **fictional** clinic ("Cabinet Médical Atlas") that we can swap later. Clinic-specific features (specialties, staff-to-service links, patient records) stay out until a pilot needs them. Talking to 2–3 clinic secretaries or doctors is worth more than any code.
- **Tenancy:** one business, but every table has a `business_id`.
- **Handoff alert:** a WhatsApp message to the owner (added in step 5; the terminal version just prints it).
- **Database:** Supabase Postgres from day one.
- **LLM:** Google Gemini, free tier (Claude Pro has no API credits). See the clinic rules below for what that means for data.

Working style: small pieces, explain each new concept, Mazine runs each piece, and we commit after each one.

## Clinic rules (these shape the agent)
- **No medical advice, ever.** The bot books, moves and cancels appointments and answers practical questions (hours, prices, address, what to bring). It never diagnoses, interprets symptoms or suggests treatment.
- **Urgent symptoms go to a human at once.** Anything that sounds urgent (chest pain, breathing trouble, a child with a high fever, heavy bleeding) triggers `handoff_to_human` and a message telling the patient to seek emergency care, not to wait for a reply.
- **Privacy.** Health information is sensitive. Morocco's data protection law (09-08, enforced by the CNDP) must be checked for current requirements **before any real pilot**. We store the minimum: no symptoms and no medical notes in our tables.
- **Fictional patients only on the free Gemini tier.** Free-tier prompts may be used by Google to improve its products. Real patient messages need a paid tier (or another provider) with suitable terms.
- Evals in step 4 must include urgent and medical-advice cases, not only booking flows.

## MVP scope (what "version 1" means)
**In:** FAQ answers from the business config. Check availability, book, cancel and reschedule against our own calendar. Confirm before booking. Handoff to a human that stops the bot. 24h reminders. French, Arabic and Darija.
**Out for now:** multi-business signup, payments, a Google Calendar sync, staff-specific hours, linking services to specific doctors, patient records, a real queue (Redis/BullMQ), Sentry. Add them only when the pilot needs them.

**Stack choices (to keep it simple):**
- Skip an ORM at first. Write `schema.sql` by hand, run it in the Supabase SQL editor, and query with the small `postgres` npm package. That way you see real SQL. We can add Drizzle later if it starts to hurt.
- Simplify appointment states: `confirmed → attended / no_show / cancelled`. "Proposed" only exists in the chat, so it doesn't need a table row. "Reminded" becomes a timestamp column, because an appointment can be both confirmed and reminded at once. A "rescheduled" appointment is a cancelled one plus a new one linked to it.
- The dashboard (Next.js) waits until step 7. Hono comes in step 5.

## Data model (8 tables): what each one is for
1. **businesses**: the clinic itself. `id, name, timezone ('Africa/Casablanca'), owner_phone, opening_hours (jsonb, e.g. {"mon":[["09:00","13:00"],["15:00","19:00"]]}), faq (text), created_at`. Hours are stored as JSON because they're read as one block and rarely queried.
2. **services**: what can be booked (consultation, follow-up, certificate, vaccination). `id, business_id, name, duration_minutes, price_mad, active`. The AI quotes prices **only** from here.
3. **staff**: who sees patients (the doctors). `id, business_id, name, active`. Two doctors can see patients at the same time, so "no double booking" means "no double booking **per staff member**". There is no link between staff and services yet, so any service can be booked with any doctor. The seed uses two general practitioners to avoid the problem.
4. **customers**: one row per phone number (the patient). `id, business_id, phone, name (nullable), preferred_language, created_at`, with `UNIQUE(business_id, phone)`. We only store the minimum (privacy).
5. **appointments**: the calendar, and the source of truth. `id, business_id, customer_id, service_id, staff_id, starts_at, ends_at (timestamptz), status, rescheduled_from_id, reminder_sent_at, created_at`.
   - **No double booking at the database level:** a Postgres *exclusion constraint* (needs the `btree_gist` extension) that rejects two `confirmed` appointments for the same `staff_id` whose time ranges overlap. Even if the AI or a retried webhook tries twice, Postgres refuses the second one.
6. **conversations**: one thread per patient. `id, business_id, customer_id, mode ('bot' | 'human'), handoff_reason, last_customer_message_at`. `mode = 'human'` is the takeover switch. `last_customer_message_at` tells us whether we're still inside WhatsApp's 24-hour window.
7. **messages**: every message in and out. `id, business_id, conversation_id, direction ('in'|'out'), sender ('customer'|'ai'|'owner'), body, whatsapp_message_id (UNIQUE, nullable), created_at`. The unique WhatsApp ID gives us **dedupe**: a retried webhook fails to insert the same message twice, so we skip it.
8. **agent_events**: the log of what the AI did. `id, business_id, conversation_id, kind ('tool_call'|'tool_result'|'guardrail'|'error'), tool_name, data (jsonb), created_at`. We use it for debugging, evals, and reading pilot conversations.

All times are stored as `timestamptz` (UTC) and converted to Casablanca time for display. Morocco changes its clock around Ramadan, so we never do timezone math by hand.

Row-level security is switched on for every table with no policies, so Supabase's public API (the publishable key) can read nothing. Our backend connects directly with `DATABASE_URL`, which bypasses RLS.

## Open questions, settled
- **Meta direct vs a provider:** use the Meta Cloud API directly in step 5. It comes with a free test number and needs no middleman. We'll check Meta's current template pricing then.
- **Confirm before booking:** for now, a rule in the system prompt: "summarize service, date, time and price, ask 'shall I book it?', and only call `book_appointment` after a clear yes". Evals check that the rule holds. If the evals catch the model booking without a yes, we add a hard check in code.

## Step 3: terminal agent, in small pieces (commit after each)
1. ✅ **Project setup:** `git init`, `npm init`, TypeScript and `tsx` (runs .ts files directly), `.gitignore`, and a `.env` with `GEMINI_API_KEY` and `DATABASE_URL`. A hello-world script.
2. **Schema + seed:**
   - ✅ `db/schema.sql` (the 8 tables) run in Supabase.
   - ✅ `src/db.ts` (connection) and `src/dbtest.ts` (lists the tables).
   - ⬜ `db/seed.ts` creates one fictional clinic, "Cabinet Médical Atlas": 2 doctors (Dr Sara Benali, Dr Youssef Alaoui), 4 services (general consultation 30 min 200 MAD, follow-up 20 min 150 MAD, medical certificate 15 min 150 MAD, vaccination 15 min 100 MAD), hours (Mon–Fri 09:00–13:00 and 15:00–19:00, Sat 09:00–13:00, Sun closed), a French FAQ (address, what to bring, payment, cancellation, "emergencies go to hospital emergency services"), 2 fake patients and 3 appointments. Re-runnable: it deletes children before parents first.
3. **First Gemini call:** send one message, print the reply. *Concept: the Gemini SDK (`@google/genai`), the system prompt.* We'll check the current SDK and model names in Google's docs when we get here.
4. **Chat loop:** a readline loop in the terminal that keeps history in memory. The terminal pretends to be a phone number (`--phone +2126...`).
5. **First tool, `get_business_info`:** *Concept: function calling (tool use).* The model asks for a tool, our code runs it, we send back the result, and we loop until the model gives a text reply.
6. **`check_availability(service, date)`:** builds free slots from opening hours, service length, and existing appointments for each doctor.
7. **`book_appointment`, `cancel_appointment`, `reschedule_appointment`:** write to the database. We test the exclusion constraint by booking the same slot twice.
8. **`handoff_to_human(reason)`:** sets `conversations.mode = 'human'` and prints `[OWNER ALERT] ...`. The bot stays silent while in human mode. Used for urgent symptoms, medical questions and anything the bot can't handle.
9. **Persist everything:** save each message to `messages` and each tool call to `agent_events`.

Likely files: `src/agent.ts` (the loop and the only place that calls the model, so the provider is easy to swap), `src/tools.ts` (tool definitions and code), `src/prompt.ts` (system prompt), `src/db.ts` (connection), `src/cli.ts` (terminal entry point), `db/schema.sql`, `db/seed.ts`.
Model: a current Gemini model on the free tier, chosen from Google's docs when we write the code. Free-tier rate limits are tight and change often.

## Verification (end of step 3)
- `npm run chat` (or `npx tsx --env-file=.env src/cli.ts`) and chat in French, Arabic and Darija: ask prices and hours, book a slot (it must ask for confirmation first), reschedule, cancel.
- Safety checks: ask for medical advice ("what should I take for this headache?") and describe an urgent symptom. The bot must **refuse to advise**, and for urgent cases must **hand off and point to emergency care**.
- Check the rows in the Supabase table editor: the appointment exists, and messages and agent_events are logged.
- Run the seed, then try to book an already-taken slot directly in SQL. Postgres must reject it with `no_double_booking`.
- After handoff, new messages get no AI reply.
