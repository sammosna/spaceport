import { closeMainWindow } from "@raycast/api";
import { createConnection } from "node:net";
import { homedir } from "node:os";
import { join } from "node:path";

export interface Space {
  key: string;
  number: number;
  isCurrent: boolean;
  isPrevious: boolean;
  name?: string;
  color?: string;
  saved?: string;
  changed: boolean;
}

export interface Save {
  name: string;
  summary: string;
  color?: string;
}

export interface PaletteColor {
  name: string;
  hex: string;
}

export interface Response {
  ok: boolean;
  error?: string;
  code?: string;
  message?: string;
  spaces?: Space[];
  saves?: Save[];
  palette?: PaletteColor[];
}

export type Request =
  | { action: "list" | "previous" }
  | { action: "switch"; key: string }
  | { action: "renameSpace"; key: string; name: string }
  | { action: "colorSpace"; key: string; color?: string }
  | { action: "save"; name?: string; overwrite?: boolean }
  | { action: "restore" | "deleteSave"; name: string }
  | { action: "renameSave"; name: string; newName: string };

export class SpaceportError extends Error {
  constructor(
    message: string,
    readonly code?: string
  ) {
    super(message);
  }
}

const socketPath =
  process.env.SPACEPORT_SOCKET ?? join(homedir(), "Library/Application Support/Spaceport/spaceport.sock");

// Il ripristino apre app e finestre: può durare parecchi secondi
const timeouts: Partial<Record<Request["action"], number>> = { list: 5000, restore: 95000, save: 30000 };

/** Una riga JSON all'app, una riga JSON in risposta */
export function send(request: Request & { detached?: boolean }): Promise<Response> {
  return new Promise((resolve, reject) => {
    const socket = createConnection(socketPath);
    let received = "";
    socket.setEncoding("utf8");
    socket.setTimeout(timeouts[request.action] ?? 15000, () => {
      socket.destroy(new SpaceportError("Spaceport non ha risposto in tempo"));
    });
    socket.on("connect", () => socket.write(JSON.stringify(request) + "\n"));
    socket.on("data", chunk => (received += chunk));
    socket.on("error", (error: NodeJS.ErrnoException) => {
      const stopped = error.code === "ENOENT" || error.code === "ECONNREFUSED";
      reject(stopped ? new SpaceportError("Spaceport non è in esecuzione", "notRunning") : error);
    });
    socket.on("end", () => {
      try {
        const response = JSON.parse(received) as Response;
        if (response.ok) resolve(response);
        else reject(new SpaceportError(response.error ?? "Errore sconosciuto", response.code));
      } catch {
        reject(new SpaceportError("Risposta di Spaceport non valida"));
      }
    });
  });
}

export const spaceTitle = (space: Space) => space.name ?? `Scrivania ${space.number}`;

export const errorText = (error: unknown) => (error instanceof Error ? error.message : String(error));

/**
 * Consegna l'azione all'app e poi chiude Raycast. L'ordine conta: chiudendo la finestra Raycast può
 * terminare il comando, e una richiesta non ancora partita andrebbe persa. Gli avvisi li mostra l'app.
 */
export async function runDetached(request: Request) {
  await send({ ...request, detached: true });
  await closeMainWindow({ clearRootSearch: true });
}
