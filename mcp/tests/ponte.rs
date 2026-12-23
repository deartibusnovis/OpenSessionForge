//! Il ponte vero, avviato come lo avvia un client MCP, contro un'app finta.
#![cfg(feature = "app")]

use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{Receiver, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use osf_mcp::app::{FinestraApp, Futuro, Interfaccia, Server};
use osf_mcp::{Domanda, Testo};
use serde_json::{Value, json};

#[derive(Default)]
struct Finta {
    abbina: bool,
    richieste: AtomicU32,
    app_bloccata: bool,
    scheda_bloccata: bool,
    senza_consenso: bool,
    /// La scheda si blocca mentre si legge.
    blocca_leggendo: bool,
    lette: u32,
}

#[derive(Clone, Default)]
struct App(Arc<Mutex<Finta>>);

impl App {
    fn con(f: impl FnOnce(&mut Finta)) -> Self {
        let a = Self::default();
        a.0.lock().unwrap().abbina = true;
        f(&mut a.0.lock().unwrap());
        a
    }
}

impl Interfaccia for App {
    fn abbina(&self, nome: String) -> Futuro<bool> {
        assert_eq!(nome, "prova");
        let f = self.0.lock().unwrap();
        f.richieste.fetch_add(1, Ordering::Relaxed);
        let si = f.abbina;
        Box::pin(async move { si })
    }

    fn finestre(&self) -> Futuro<Vec<FinestraApp>> {
        let leggibile = !self.0.lock().unwrap().senza_consenso;
        let f = |chiave: &str, leggibile| FinestraApp {
            chiave: chiave.into(),
            nome: format!("nome-{chiave}"),
            sessione: format!("Lab/{chiave}"),
            stato: "collegata".into(),
            leggibile,
        };
        let v = vec![f("scheda-0", leggibile), f("scheda-1", false)];
        Box::pin(async move { v })
    }

    fn leggi(&self, chiave: String, domanda: Domanda) -> Futuro<Option<Testo>> {
        assert_eq!(chiave, "scheda-0");
        let mut f = self.0.lock().unwrap();
        f.lette += 1;
        f.scheda_bloccata |= f.blocca_leggendo;
        let righe = vec![match domanda {
            Domanda::Righe { da, massimo, .. } => format!("da {da:?} massimo {massimo}"),
            _ => "lab$ id".into(),
        }];
        Box::pin(async move {
            Some(Testo {
                nome: "nome".into(),
                righe,
                segno: "80:7".into(),
                ..Testo::default()
            })
        })
    }

    fn bloccata(&self, chiave: Option<&str>) -> bool {
        let f = self.0.lock().unwrap();
        match chiave {
            None => f.app_bloccata,
            Some(_) => f.scheda_bloccata,
        }
    }
}

struct Banco {
    server: Arc<Server>,
    dir: PathBuf,
}

impl Drop for Banco {
    fn drop(&mut self) {
        self.server.ferma();
        let _ = std::fs::remove_dir_all(&self.dir);
    }
}

fn banco(app: &App) -> Banco {
    static N: AtomicU32 = AtomicU32::new(0);
    let n = N.fetch_add(1, Ordering::Relaxed);
    let dir = std::env::temp_dir().join(format!("osf-mcp-{}-{n}", std::process::id()));
    let _ = std::fs::remove_dir_all(&dir);
    let server = Server::nuovo(dir.join("agenti.json"), dir.join("mcp"), Box::new(app.clone())).unwrap();
    server.attiva(true).unwrap();
    Banco { server, dir }
}

struct Client {
    figlio: Child,
    ingresso: ChildStdin,
    righe: Receiver<Value>,
    n: u32,
}

impl Drop for Client {
    fn drop(&mut self) {
        let _ = self.figlio.kill();
        let _ = self.figlio.wait();
    }
}

impl Client {
    fn nuovo(b: &Banco) -> Self {
        let mut figlio = Command::new(env!("CARGO_BIN_EXE_osf-mcp"))
            .env("OSF_MCP_CARTELLA", b.dir.join("mcp"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .unwrap();
        let (tx, righe) = channel();
        let uscita = BufReader::new(figlio.stdout.take().unwrap());
        std::thread::spawn(move || {
            for r in uscita.lines() {
                let _ = tx.send(serde_json::from_str(&r.unwrap()).unwrap());
            }
        });
        let ingresso = figlio.stdin.take().unwrap();
        Self {
            figlio,
            ingresso,
            righe,
            n: 0,
        }
    }

    fn manda(&mut self, v: Value) {
        writeln!(self.ingresso, "{v}").unwrap();
    }

    async fn ricevi(&self) -> Value {
        for _ in 0..1000 {
            if let Ok(v) = self.righe.try_recv() {
                return v;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        panic!("nessuna risposta");
    }

    async fn chiedi(&mut self, metodo: &str, parametri: Value) -> Value {
        self.n += 1;
        let id = self.n;
        self.manda(json!({"jsonrpc": "2.0", "id": id, "method": metodo, "params": parametri}));
        let r = self.ricevi().await;
        assert_eq!(r["id"], id);
        r
    }

    async fn vecchio(b: &Banco) -> Self {
        let mut c = Self::nuovo(b);
        let p = json!({"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "prova", "version": "1"}});
        let r = c.chiedi("initialize", p).await;
        assert_eq!(r["result"]["protocolVersion"], "2025-06-18");
        assert!(r["result"].get("resultType").is_none());
        c.manda(json!({"jsonrpc": "2.0", "method": "notifications/initialized"}));
        c
    }

    /// Testo della risposta e se e' un errore.
    async fn usa(&mut self, strumento: &str, argomenti: Value) -> (String, bool) {
        let p = json!({"name": strumento, "arguments": argomenti});
        let r = self.chiedi("tools/call", p).await;
        let r = &r["result"];
        (
            r["content"][0]["text"].as_str().unwrap().into(),
            r["isError"].as_bool().unwrap(),
        )
    }

    async fn finestra(&mut self) -> String {
        let (t, _) = self.usa("list_sessions", json!({})).await;
        let v: Value = serde_json::from_str(&t).unwrap();
        v["windows"][0]["window_id"].as_str().unwrap().into()
    }
}

#[tokio::test]
async fn abbinamento_elenco_lettura_e_revoca() {
    let app = App::con(|_| {});
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let nomi = c.chiedi("tools/list", json!({})).await;
    let nomi: Vec<&str> = nomi["result"]["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|t| t["name"].as_str().unwrap())
        .collect();
    // Prima tappa: niente invio e niente apertura.
    assert_eq!(nomi, ["list_sessions", "read_screen", "read_scrollback"]);

    let (t, errore) = c.usa("list_sessions", json!({})).await;
    assert!(!errore, "{t}");
    assert!(t.contains("nome-scheda-0") && !t.contains("nome-scheda-1"), "{t}");
    assert!(t.contains("\"other_open_windows_without_your_access\": 1"), "{t}");
    assert!(t.contains("Collega agente AI"), "{t}");
    let id = c.finestra().await;
    let (t, _) = c.usa("read_screen", json!({"window_id": id})).await;
    assert!(t.ends_with("lab$ id") && t.contains("cursor: 80:7"), "{t}");
    let (t, _) = c
        .usa(
            "read_scrollback",
            json!({"window_id": id, "cursor": "80:7", "max_lines": 5}),
        )
        .await;
    assert!(t.ends_with("da Some(\"80:7\") massimo 5"), "{t}");
    // L'altra finestra esiste ma non e' collegata.
    let altra = id.replace("scheda-0", "scheda-1");
    let (t, errore) = c.usa("read_screen", json!({"window_id": altra})).await;
    assert!(errore && t.contains("non collegata"), "{t}");

    // Un secondo avvio del ponte usa lo stesso abbinamento.
    let mut altro = Client::vecchio(&b).await;
    assert_eq!(altro.finestra().await, id);
    assert_eq!(app.0.lock().unwrap().richieste.load(Ordering::Relaxed), 1);

    // Sul disco c'e' l'impronta del token, non il token.
    let salvato = std::fs::read_to_string(b.dir.join("agenti.json")).unwrap();
    let token = std::fs::read_dir(b.dir.join("mcp"))
        .unwrap()
        .map(|f| f.unwrap().path())
        .find(|f| f.extension().is_some_and(|e| e == "txt"))
        .unwrap();
    assert!(!salvato.contains(std::fs::read_to_string(token).unwrap().trim()));

    let client = b.server.client();
    assert_eq!(client.len(), 1);
    assert!(client[0].ultimo.is_some());
    app.0.lock().unwrap().abbina = false;
    b.server.revoca(&client[0].id).unwrap();
    let (t, errore) = c.usa("read_screen", json!({"window_id": id})).await;
    assert!(errore && !t.contains("lab$"), "{t}");
}

#[tokio::test]
async fn blocchi_e_consenso_tolto() {
    let app = App::con(|_| {});
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let id = c.finestra().await;
    let leggi = json!({"window_id": id});

    app.0.lock().unwrap().blocca_leggendo = true;
    let (t, errore) = c.usa("read_screen", leggi.clone()).await;
    assert!(errore && t.contains("bloccata"), "bloccata durante la lettura: {t}");
    let lette = app.0.lock().unwrap().lette;
    let (t, errore) = c.usa("read_screen", leggi.clone()).await;
    assert!(errore && t.contains("bloccata"), "{t}");
    assert_eq!(
        app.0.lock().unwrap().lette,
        lette,
        "a scheda bloccata non si legge nemmeno"
    );
    assert!(
        c.usa("list_sessions", json!({}))
            .await
            .0
            .contains("bloccata: non si legge")
    );

    *app.0.lock().unwrap() = Finta {
        senza_consenso: true,
        ..Finta::default()
    };
    assert!(c.usa("read_screen", leggi.clone()).await.1);
    app.0.lock().unwrap().app_bloccata = true;
    let (t, errore) = c.usa("list_sessions", json!({})).await;
    assert!(errore && !t.contains("windows"), "{t}");
}

#[tokio::test]
async fn rifiuto_e_server_spento() {
    let app = App::con(|f| f.abbina = false);
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    for _ in 0..2 {
        let (t, errore) = c.usa("list_sessions", json!({})).await;
        assert!(errore && t.contains("non ha accettato"), "{t}");
    }
    let richieste = app.0.lock().unwrap().richieste.load(Ordering::Relaxed);
    assert_eq!(richieste, 1, "dopo un rifiuto la finestra non torna subito");
    assert!(b.server.client().is_empty());

    b.server.consenti_tutte(true).unwrap();
    b.server.scollega_tutto().unwrap();
    assert!(!b.server.attivo() && !b.server.tutte());
    let (t, errore) = c.usa("list_sessions", json!({})).await;
    assert!(errore && t.contains("non risponde"), "{t}");

    // Riaperta, l'app ricorda che era spento.
    let di_nuovo = Server::nuovo(b.dir.join("agenti.json"), b.dir.join("mcp"), Box::new(app.clone())).unwrap();
    di_nuovo.riprendi().unwrap();
    assert!(c.usa("list_sessions", json!({})).await.1);
}

#[tokio::test]
async fn protocollo_senza_stato() {
    let app = App::con(|_| {});
    let b = banco(&app);
    let mut c = Client::nuovo(&b);
    let meta = |v: &str| {
        json!({"_meta": {
            "io.modelcontextprotocol/protocolVersion": v,
            "io.modelcontextprotocol/clientInfo": {"name": "prova", "version": "1"},
            "io.modelcontextprotocol/clientCapabilities": {},
        }})
    };
    let r = c.chiedi("server/discover", meta("2026-07-28")).await;
    assert_eq!(r["result"]["supportedVersions"], json!(["2026-07-28"]));
    assert_eq!(r["result"]["resultType"], "complete");
    let r = c.chiedi("tools/list", meta("2026-07-28")).await;
    assert!(r["result"]["ttlMs"].is_number());
    let mut p = meta("2026-07-28");
    p["name"] = json!("list_sessions");
    let r = c.chiedi("tools/call", p.clone()).await;
    assert_eq!(r["result"]["isError"], false, "{r}");
    assert_eq!(r["result"]["resultType"], "complete");

    let r = c.chiedi("tools/list", meta("1900-01-01")).await;
    assert_eq!(r["error"]["code"], -32022);
    p["name"] = json!("send_input");
    assert_eq!(c.chiedi("tools/call", p).await["error"]["code"], -32602);
    assert_eq!(c.chiedi("resources/list", json!({})).await["error"]["code"], -32601);
    c.manda(json!([1]));
    assert_eq!(c.ricevi().await["error"]["code"], -32600);
    writeln!(c.ingresso, "non json").unwrap();
    assert_eq!(c.ricevi().await["error"]["code"], -32700);
}
