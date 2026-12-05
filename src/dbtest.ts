import { sql } from "./db.js";

const tables = await sql`select table_name from information_schema.tables where table_schema = 'public'`;
console.log(tables);

await sql.end();