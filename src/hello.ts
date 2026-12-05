// Our first TypeScript file. It reads one setting from .env and prints a greeting.

// `process.env` holds environment variables. Its values are `string | undefined`,
// because a variable might not be set, so we fall back to a default.
const businessName: string = process.env.BUSINESS_NAME ?? "Unknown business";

function greet(name: string): string {
  return `Hello from the receptionist of ${name}!`;
}

console.log(greet(businessName));
