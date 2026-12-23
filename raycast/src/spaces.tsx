import {
  Action,
  ActionPanel,
  Alert,
  Color,
  confirmAlert,
  Form,
  Icon,
  Image,
  List,
  open,
  showToast,
  Toast,
  useNavigation
} from "@raycast/api";
import { homedir } from "node:os";
import { join } from "node:path";
import { useCallback, useEffect, useState } from "react";
import {
  errorText,
  PaletteColor,
  Request,
  Response,
  runDetached,
  Save,
  send,
  Space,
  SpaceportError,
  spaceTitle
} from "./client";

const SYSTEM_COLOR = "system";

const dot = (hex?: string): Image.ImageLike => ({ source: Icon.CircleFilled, tintColor: hex ?? Color.Blue });

export default function Command() {
  const [data, setData] = useState<Response>();
  const [error, setError] = useState<unknown>();

  const load = useCallback(async () => {
    try {
      setData(await send({ action: "list" }));
      setError(undefined);
    } catch (error) {
      setError(error);
    }
  }, []);

  useEffect(() => {
    load();
  }, [load]);

  /** Modifica che lascia aperta la lista */
  const change = async (request: Request, done: string) => {
    try {
      await send(request);
      await showToast({ style: Toast.Style.Success, title: done });
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: "Non riuscito", message: errorText(error) });
    }
    await load();
  };

  if (error) return <Unavailable error={error} retry={load} />;

  const spaces = data?.spaces ?? [];
  const saves = data?.saves ?? [];
  const palette = data?.palette ?? [];
  // Aprendo la lista è già selezionato lo spazio precedente: basta Invio per tornarci
  const previous = spaces.find(space => space.isPrevious)?.key;

  return (
    <List isLoading={!data} searchBarPlaceholder="Cerca uno spazio o un salvataggio" selectedItemId={previous}>
      <List.Section title="Spazi">
        {spaces.map(space => (
          <List.Item
            key={space.key}
            id={space.key}
            icon={space.name ? dot(space.color) : { source: Icon.Circle, tintColor: Color.SecondaryText }}
            title={spaceTitle(space)}
            subtitle={space.name ? `Scrivania ${space.number}` : undefined}
            keywords={[String(space.number), "scrivania", ...(space.saved ? [space.saved] : [])]}
            accessories={accessories(space)}
            actions={<SpaceActions space={space} palette={palette} change={change} reload={load} />}
          />
        ))}
      </List.Section>
      <List.Section title="Salvataggi">
        {saves.map(save => (
          <List.Item
            key={save.name}
            id={`save:${save.name}`}
            icon={{ source: Icon.Tray, tintColor: save.color ?? Color.SecondaryText }}
            title={save.name}
            subtitle={save.summary}
            actions={<SaveActions save={save} change={change} reload={load} />}
          />
        ))}
      </List.Section>
    </List>
  );
}

function accessories(space: Space): List.Item.Accessory[] {
  const items: List.Item.Accessory[] = [];
  if (space.changed) items.push({ tag: { value: "Da aggiornare", color: Color.Yellow } });
  if (space.isCurrent) items.push({ text: "Sei qui" });
  else if (space.isPrevious) items.push({ text: "Precedente" });
  return items;
}

type Change = (request: Request, done: string) => Promise<void>;

async function runOutside(request: Request) {
  try {
    await runDetached(request);
  } catch (error) {
    await showToast({ style: Toast.Style.Failure, title: "Non riuscito", message: errorText(error) });
  }
}

function SpaceActions(props: { space: Space; palette: PaletteColor[]; change: Change; reload: () => Promise<void> }) {
  const { space, palette, change, reload } = props;
  const { key } = space;
  return (
    <ActionPanel>
      <Action title="Vai allo Spazio" icon={Icon.ArrowRight} onAction={() => runOutside({ action: "switch", key })} />
      <Action.Push
        title="Modifica Nome e Colore"
        icon={Icon.Pencil}
        shortcut={{ modifiers: ["cmd"], key: "e" }}
        target={<EditSpace space={space} palette={palette} reload={reload} />}
      />
      {space.name && (
        <ActionPanel.Submenu title="Cambia Colore" icon={Icon.EyeDropper} shortcut={{ modifiers: ["cmd"], key: "l" }}>
          <Action
            title="Colore di Sistema"
            icon={dot()}
            onAction={() => change({ action: "colorSpace", key }, "Colore cambiato")}
          />
          {palette.map(({ name, hex }) => (
            <Action
              key={hex}
              title={name}
              icon={dot(hex)}
              onAction={() => change({ action: "colorSpace", key, color: hex }, "Colore cambiato")}
            />
          ))}
        </ActionPanel.Submenu>
      )}
      {space.isCurrent && (space.saved || space.name) && (
        <Action
          title={space.saved ? "Aggiorna Salvataggio" : "Salva Spazio"}
          icon={Icon.SaveDocument}
          shortcut={{ modifiers: ["cmd"], key: "s" }}
          onAction={() => runOutside({ action: "save" })}
        />
      )}
    </ActionPanel>
  );
}

function SaveActions({ save, change, reload }: { save: Save; change: Change; reload: () => Promise<void> }) {
  const remove = async () => {
    const confirmed = await confirmAlert({
      title: `Eliminare il salvataggio «${save.name}»?`,
      message: "Non si può annullare. Le finestre aperte restano dove sono.",
      primaryAction: { title: "Elimina", style: Alert.ActionStyle.Destructive }
    });
    if (confirmed) await change({ action: "deleteSave", name: save.name }, "Salvataggio eliminato");
  };
  return (
    <ActionPanel>
      <Action
        title="Ripristina Qui"
        icon={Icon.Download}
        onAction={() => runOutside({ action: "restore", name: save.name })}
      />
      <Action.Push
        title="Rinomina"
        icon={Icon.Pencil}
        shortcut={{ modifiers: ["cmd"], key: "e" }}
        target={<RenameSave save={save} reload={reload} />}
      />
      <Action
        title="Elimina"
        icon={Icon.Trash}
        style={Action.Style.Destructive}
        shortcut={{ modifiers: ["ctrl"], key: "x" }}
        onAction={remove}
      />
    </ActionPanel>
  );
}

function EditSpace({ space, palette, reload }: { space: Space; palette: PaletteColor[]; reload: () => Promise<void> }) {
  const { pop } = useNavigation();
  const { key, color } = space;
  const custom = color && !palette.some(({ hex }) => hex === color);

  const submit = async (values: { name: string; color: string }) => {
    const newColor = values.color === SYSTEM_COLOR ? undefined : values.color;
    try {
      if (values.name.trim() !== (space.name ?? "")) await send({ action: "renameSpace", key, name: values.name });
      if (newColor !== color) await send({ action: "colorSpace", key, color: newColor });
      await reload();
      pop();
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: "Non riuscito", message: errorText(error) });
    }
  };

  return (
    <Form
      navigationTitle={`Scrivania ${space.number}`}
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Salva" icon={Icon.Check} onSubmit={submit} />
        </ActionPanel>
      }
    >
      <Form.TextField id="name" title="Nome" placeholder="Vuoto per toglierlo" defaultValue={space.name} />
      <Form.Dropdown id="color" title="Colore" defaultValue={color ?? SYSTEM_COLOR}>
        <Form.Dropdown.Item value={SYSTEM_COLOR} title="Colore di sistema" icon={dot()} />
        {custom && <Form.Dropdown.Item value={color} title={`Personalizzato ${color}`} icon={dot(color)} />}
        {palette.map(({ name, hex }) => (
          <Form.Dropdown.Item key={hex} value={hex} title={name} icon={dot(hex)} />
        ))}
      </Form.Dropdown>
    </Form>
  );
}

function RenameSave({ save, reload }: { save: Save; reload: () => Promise<void> }) {
  const { pop } = useNavigation();
  const [error, setError] = useState<string>();

  const submit = async ({ name }: { name: string }) => {
    if (name.trim() === save.name) return pop();
    try {
      await send({ action: "renameSave", name: save.name, newName: name });
      await reload();
      pop();
    } catch (error) {
      setError(errorText(error));
    }
  };

  return (
    <Form
      navigationTitle="Rinomina salvataggio"
      actions={
        <ActionPanel>
          <Action.SubmitForm title="Rinomina" icon={Icon.Check} onSubmit={submit} />
        </ActionPanel>
      }
    >
      <Form.TextField
        id="name"
        title="Nome"
        defaultValue={save.name}
        error={error}
        onChange={() => setError(undefined)}
      />
    </Form>
  );
}

function Unavailable({ error, retry }: { error: unknown; retry: () => Promise<void> }) {
  const notRunning = error instanceof SpaceportError && error.code === "notRunning";
  const start = async () => {
    try {
      await open(join(homedir(), "Applications/Spaceport.app"));
      await new Promise(resolve => setTimeout(resolve, 1500));
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: "Avvio non riuscito", message: errorText(error) });
    }
    await retry();
  };
  return (
    <List>
      <List.EmptyView
        icon={Icon.Warning}
        title={errorText(error)}
        description={notRunning ? "Premi Invio per avviarlo" : "Premi Invio per riprovare"}
        actions={
          <ActionPanel>
            {notRunning && <Action title="Avvia Spaceport" icon={Icon.Play} onAction={start} />}
            <Action title="Riprova" icon={Icon.ArrowClockwise} onAction={retry} />
          </ActionPanel>
        }
      />
    </List>
  );
}
