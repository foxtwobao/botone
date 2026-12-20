import type { NativeExecutionStart } from "@rakazo/adapter-kit";
import type { Prisma } from "@rakazo/db";
import { storedMessageBlocks } from "@rakazo/db";
import { MAX_CONTEXT_MESSAGE_LENGTH } from "@rakazo/native-runtime/wire";

/** Spend the context budget on the newest messages, then replay them in conversation order. */
export async function nativeContext(
  db: Prisma.TransactionClient,
  where: Prisma.MessageWhereInput & { threadId: string },
  take: number,
) {
  const history = await db.message.findMany({
    where,
    orderBy: { seq: "desc" },
    select: { id: true, role: true, blocks: true },
    take,
  });
  const context: NonNullable<NativeExecutionStart["context"]> = [];
  let remaining = 200_000;
  for (const message of history) {
    if (!remaining) break;
    const role = message.role === "bot" ? "assistant" : message.role;
    if (role !== "user" && role !== "assistant" && role !== "system") continue;
    const content = storedMessageBlocks(message)
      .filter((block) => block.kind === "text")
      .map((block) => block.text)
      .join("\n")
      .slice(-Math.min(remaining, MAX_CONTEXT_MESSAGE_LENGTH))
      .replace(/^[\uDC00-\uDFFF]/u, "");
    if (!content) continue;
    remaining -= content.length;
    context.push({ role, content });
  }
  return context.reverse();
}
