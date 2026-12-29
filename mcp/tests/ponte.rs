//! Il ponte vero, avviato come lo avvia un client MCP, contro un'app finta.
#![cfg(feature = "app")]

use std::io::{BufRead, BufReader, Write};
use std::path::PathBuf;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::{AtomicU32, Ordering};
use std::sync::mpsc::{Receiver, channel};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use osf_mcp::app::{DaConfermare, FinestraApp, Futuro, Interfaccia, Server};
use osf_mcp::{Azione, Domanda, Invio, Testo};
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
    invio: Invio,
    senza_conferma: bool,
    completo: bool,
    impedimento: Option<String>,
    riga_a_meta: bool,
    /// Risposta alla conferma; `None` = l'utente non c'e'.
    conferma: Option<bool>,
    /// Il consenso a scrivere sparisce mentre l'utente decide.
    revoca_confermando: bool,
    chieste: Vec<(String, Option<String>)>,
    chiuse: u32,
    inviate: Vec<String>,
    aperte: Vec<String>,
    /// L'app non riesce ad aprire.
    non_apre: bool,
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
        let (leggibile, invio, senza_conferma, completo, impedimento, riga_a_meta) = {
            let f = self.0.lock().unwrap();
            (
                !f.senza_consenso,
                f.invio,
                f.senza_conferma,
                f.completo,
                f.impedimento.clone(),
                f.riga_a_meta,
            )
        };
        let f = |chiave: &str, leggibile| FinestraApp {
            chiave: chiave.into(),
            nome: format!("nome-{chiave}"),
            sessione: format!("Lab/{chiave}"),
            stato: "collegata".into(),
            leggibile,
            invio,
            senza_conferma,
            completo,
            impedimento: impedimento.clone(),
            riga_a_meta,
            schermo_intero: false,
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

    fn conferma(&self, chiave: String, cosa: DaConfermare) -> Futuro<bool> {
        assert_eq!((chiave.as_str(), cosa.client.as_str()), ("scheda-0", "prova"));
        let mut f = self.0.lock().unwrap();
        f.chieste.push((cosa.azione, cosa.motivo));
        if f.revoca_confermando {
            f.invio = Invio::No;
        }
        let si = f.conferma;
        Box::pin(async move {
            match si {
                Some(si) => si,
                None => std::future::pending().await,
            }
        })
    }

    fn chiudi_conferma(&self) -> Futuro<()> {
        self.0.lock().unwrap().chiuse += 1;
        Box::pin(async {})
    }

    fn invia(&self, chiave: String, azione: Azione, secondi: u32) -> Futuro<Result<Testo, String>> {
        assert_eq!(chiave, "scheda-0");
        self.0.lock().unwrap().inviate.push(azione.descrizione());
        Box::pin(async move {
            Ok(Testo {
                nome: "nome".into(),
                righe: vec![format!("fatto in {secondi}")],
                in_corso: true,
                ..Testo::default()
            })
        })
    }

    fn apribili(&self) -> Futuro<Vec<String>> {
        Box::pin(async { vec!["Lab/scheda-0".into(), "Lab/Rete/switch".into()] })
    }

    fn apri(&self, sessione: String, _: u32) -> Futuro<Result<String, String>> {
        let mut f = self.0.lock().unwrap();
        f.aperte.push(sessione);
        let no = f.non_apre;
        Box::pin(async move {
            if no {
                Err("host mancante".into())
            } else {
                Ok("scheda-0".into())
            }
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
    // Niente chiusura di sessioni.
    assert_eq!(
        nomi,
        [
            "list_sessions",
            "list_openable_sessions",
            "open_session",
            "read_screen",
            "read_scrollback",
            "run_command",
            "send_keys",
            "wait_for"
        ]
    );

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
    assert!(errore && t.contains("è spento"), "{t}");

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

#[tokio::test]
async fn invio_con_consenso_conferma_e_registro() {
    let app = App::con(|_| {});
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let id = c.finestra().await;
    let comando = |testo: &str| json!({"window_id": id, "command": testo});
    let inviate = || app.0.lock().unwrap().inviate.clone();
    let esiti = || -> Vec<(String, String)> {
        let e = b.server.eventi(50).unwrap();
        e.into_iter().rev().map(|e| (e.azione, e.esito)).collect()
    };

    // Leggibile non vuol dire scrivibile.
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("sola lettura"), "{t}");

    // Solo a rischio: il resto parte da se'.
    app.0.lock().unwrap().invio = Invio::Rischio;
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(
        !errore && t.contains("fatto in 20") && t.contains("still_running"),
        "{t}"
    );
    assert!(app.0.lock().unwrap().chieste.is_empty());
    app.0.lock().unwrap().conferma = Some(true);
    let (t, errore) = c.usa("run_command", comando("sudo reboot")).await;
    assert!(!errore, "{t}");
    let chiesta = app.0.lock().unwrap().chieste.pop().unwrap();
    assert!(chiesta.0 == "sudo reboot" && chiesta.1.unwrap().contains("riavvia"));

    // Conferma sempre, anche dei tasti; un no non manda nulla e ferma le richieste per un po'.
    {
        let mut f = app.0.lock().unwrap();
        f.invio = Invio::Conferma;
        f.conferma = Some(false);
    }
    let (t, errore) = c.usa("send_keys", json!({"window_id": id, "keys": ["ctrl_c"]})).await;
    assert!(errore && t.contains("non ha confermato"), "{t}");
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("appena rifiutato"), "{t}");
    assert_eq!(app.0.lock().unwrap().chieste, [("[ctrl_c]".to_owned(), None)]);

    assert_eq!(inviate(), ["uptime", "sudo reboot"]);
    let atteso = [
        ("uptime", "inviato"),
        ("sudo reboot", "confermato e inviato"),
        ("[ctrl_c]", "non confermato"),
    ];
    assert_eq!(esiti(), atteso.map(|(a, e)| (a.to_owned(), e.to_owned())));

    // Cio' che non si puo' mostrare com'e' non arriva nemmeno all'utente.
    for brutto in ["ls\nreboot", "ls\u{202e}x", "\u{1b}[A", "", "x\ty"] {
        let p = json!({"name": "run_command", "arguments": comando(brutto)});
        assert_eq!(c.chiedi("tools/call", p).await["error"]["code"], -32602, "{brutto:?}");
    }
    let p = json!({"name": "send_keys", "arguments": {"window_id": id, "keys": ["f13"]}});
    assert_eq!(c.chiedi("tools/call", p).await["error"]["code"], -32602);

    {
        let mut f = app.0.lock().unwrap();
        f.invio = Invio::Rischio;
        f.impedimento = Some("l'utente sta scrivendo".into());
    }
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("sta scrivendo"), "{t}");
    app.0.lock().unwrap().impedimento = None;

    // Dopo una freccia sulla riga puo' esserci un comando vecchio.
    app.0.lock().unwrap().riga_a_meta = true;
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("ctrl_c"), "{t}");
    app.0.lock().unwrap().riga_a_meta = false;

    // Senza registro non parte nulla.
    let registro = b.dir.join("registro-agenti.jsonl");
    std::fs::remove_file(&registro).unwrap();
    std::fs::create_dir(&registro).unwrap();
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("registro"), "{t}");
    assert_eq!(inviate().len(), 2);
}

#[tokio::test]
async fn conferme_sospese() {
    let app = App::con(|f| {
        f.invio = Invio::Rischio;
        f.senza_conferma = true;
        f.conferma = Some(true);
    });
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let id = c.finestra().await;
    let comando = |testo: &str| json!({"window_id": id, "command": testo});
    let chieste = || app.0.lock().unwrap().chieste.len();
    for (testo, domande) in [
        ("uptime", 0),
        ("pct exec 100 -- uptime", 0),
        // Cancellare si conferma comunque.
        ("pct exec 100 -- rm x", 1),
    ] {
        let (t, errore) = c.usa("run_command", comando(testo)).await;
        assert!(!errore && chieste() == domande, "{testo}: {t}");
    }
    // Vale anche dove si conferma tutto; finita la sospensione si torna a chiedere.
    app.0.lock().unwrap().invio = Invio::Conferma;
    c.usa("run_command", comando("uptime")).await;
    assert_eq!(chieste(), 1);
    app.0.lock().unwrap().senza_conferma = false;
    c.usa("run_command", comando("uptime")).await;
    assert_eq!(chieste(), 2);
    let esiti: Vec<_> = b.server.eventi(9).unwrap().into_iter().rev().map(|e| e.esito).collect();
    let sospesa = "consentito senza conferma e inviato";
    let confermato = "confermato e inviato";
    assert_eq!(esiti, ["inviato", sospesa, confermato, sospesa, confermato]);
}

#[tokio::test]
async fn una_conferma_tardiva_non_invia() {
    // Consenso tolto mentre si decide.
    let app = App::con(|f| {
        f.invio = Invio::Conferma;
        f.conferma = Some(true);
        f.revoca_confermando = true;
    });
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let id = c.finestra().await;
    let (t, errore) = c
        .usa("run_command", json!({"window_id": id, "command": "uptime"}))
        .await;
    assert!(errore && t.contains("sola lettura"), "{t}");

    // Client che annulla, e client che sparisce: la richiesta sullo schermo si chiude.
    {
        let mut f = app.0.lock().unwrap();
        f.invio = Invio::Conferma;
        f.revoca_confermando = false;
        f.conferma = None;
    }
    let aspetta = async |f: &dyn Fn(&Finta) -> bool| {
        for _ in 0..500 {
            if f(&app.0.lock().unwrap()) {
                return;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        panic!("mai");
    };
    let p = json!({"name": "run_command", "arguments": {"window_id": id, "command": "uptime"}});
    let chiama = json!({"jsonrpc": "2.0", "id": 900, "method": "tools/call", "params": p});
    c.manda(chiama.clone());
    aspetta(&|f| f.chieste.len() == 2).await;
    c.manda(json!({"jsonrpc": "2.0", "method": "notifications/cancelled", "params": {"requestId": 900}}));
    aspetta(&|f| f.chiuse == 1).await;
    c.manda(chiama);
    aspetta(&|f| f.chieste.len() == 3).await;
    drop(c);
    aspetta(&|f| f.chiuse == 2).await;
    assert!(app.0.lock().unwrap().inviate.is_empty());
    for _ in 0..100 {
        if b.server.eventi(9).unwrap().len() == 3 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    let esiti: Vec<_> = b.server.eventi(9).unwrap().into_iter().map(|e| e.esito).collect();
    assert_eq!(esiti[..2], ["annullato dal client", "annullato dal client"]);
    assert!(esiti[2].starts_with("non inviato"));
}

#[tokio::test]
async fn apertura_solo_dove_si_puo() {
    let app = App::con(|_| {});
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let (t, errore) = c.usa("list_openable_sessions", json!({})).await;
    assert!(
        !errore && t.contains("Lab/scheda-0") && t.contains("Lab/Rete/switch"),
        "{t}"
    );
    let (t, _) = c.usa("list_openable_sessions", json!({"search": "SWITCH lab"})).await;
    assert!(t.contains("Lab/Rete/switch") && !t.contains("scheda-0"), "{t}");
    let (t, _) = c.usa("list_openable_sessions", json!({"search": "altro"})).await;
    assert!(t.contains("accesso AI"), "{t}");

    // Vietata o inesistente: non si apre e non si conta.
    let (t, errore) = c.usa("open_session", json!({"session": "Lab/altra"})).await;
    assert!(errore && t.contains("non apribile"), "{t}");
    assert!(app.0.lock().unwrap().aperte.is_empty());

    let apri = json!({"session": "Lab/scheda-0"});
    let (t, errore) = c.usa("open_session", apri.clone()).await;
    assert!(!errore, "{t}");
    let v: Value = serde_json::from_str(&t).unwrap();
    assert_eq!(v["window_id"], c.finestra().await);
    app.0.lock().unwrap().non_apre = true;
    let (t, errore) = c.usa("open_session", apri.clone()).await;
    assert!(errore && t.contains("host mancante"), "{t}");
    let esiti: Vec<_> = b.server.eventi(9).unwrap().into_iter().map(|e| e.esito).collect();
    assert_eq!(esiti, ["non riuscito: host mancante", "inviato", "inviato"]);

    // Senza registro non si apre nulla.
    let registro = b.dir.join("registro-agenti.jsonl");
    std::fs::remove_file(&registro).unwrap();
    std::fs::create_dir(&registro).unwrap();
    let (t, errore) = c.usa("open_session", apri.clone()).await;
    assert!(errore && t.contains("registro"), "{t}");
    assert_eq!(app.0.lock().unwrap().aperte.len(), 2);
    std::fs::remove_dir(&registro).unwrap();

    // Un agente che insiste si ferma.
    for _ in 0..2 {
        c.usa("open_session", apri.clone()).await;
    }
    let (t, errore) = c.usa("open_session", apri.clone()).await;
    assert!(errore && t.contains("ultimo minuto"), "{t}");
    assert_eq!(app.0.lock().unwrap().aperte.len(), 4);

    app.0.lock().unwrap().app_bloccata = true;
    for (s, a) in [("open_session", apri), ("list_openable_sessions", json!({}))] {
        let (t, errore) = c.usa(s, a).await;
        assert!(errore && t.contains("è bloccata") && !t.contains("Lab"), "{t}");
    }
}

/// Con il controllo completo non si chiede nemmeno per cancellare, ma permessi e registro restano.
#[tokio::test]
async fn controllo_completo() {
    let app = App::con(|f| {
        f.invio = Invio::Rischio;
        f.completo = true;
    });
    let b = banco(&app);
    let mut c = Client::vecchio(&b).await;
    let id = c.finestra().await;
    let comando = |testo: &str| json!({"window_id": id, "command": testo});
    let (t, _) = c.usa("list_sessions", json!({})).await;
    assert!(t.contains("nothing is confirmed"), "{t}");
    for testo in ["uptime", "rm -rf x", "sudo reboot"] {
        let (t, errore) = c.usa("run_command", comando(testo)).await;
        assert!(!errore, "{testo}: {t}");
    }
    assert!(app.0.lock().unwrap().chieste.is_empty());
    let eventi = b.server.eventi(9).unwrap();
    assert!(eventi.len() == 3 && eventi.iter().all(|e| e.esito.starts_with("controllo completo")));

    // Il segreto chiesto dal server lo digita l'utente anche qui.
    app.0.lock().unwrap().impedimento = Some("il server chiede un segreto".into());
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("segreto"), "{t}");
    {
        let mut f = app.0.lock().unwrap();
        f.impedimento = None;
        f.invio = Invio::No;
    }
    let (t, errore) = c.usa("run_command", comando("uptime")).await;
    assert!(errore && t.contains("sola lettura"), "{t}");
    // Tolto, una cancellazione torna a chiedere.
    {
        let mut f = app.0.lock().unwrap();
        f.invio = Invio::Rischio;
        f.completo = false;
        f.conferma = Some(true);
    }
    c.usa("run_command", comando("rm x")).await;
    assert_eq!(app.0.lock().unwrap().chieste.len(), 1);
}

/// Di serie si scrive; la scelta resta dopo il riavvio, e un file della versione prima si legge ancora.
#[tokio::test]
async fn cosa_si_scrive_nelle_sessioni_aperte() {
    let b = banco(&App::con(|_| {}));
    let file = b.dir.join("agenti.json");
    assert_eq!(b.server.aperte(), Invio::Rischio);
    assert!(!std::fs::read_to_string(&file).unwrap().contains("aperte"));
    b.server.scegli_aperte(Invio::No).unwrap();
    let riletto = Server::nuovo(file.clone(), b.dir.join("mcp"), Box::new(App::default())).unwrap();
    assert!(riletto.aperte() == Invio::No && riletto.attivo());
    riletto.scegli_aperte(Invio::Rischio).unwrap();
    assert!(!std::fs::read_to_string(&file).unwrap().contains("aperte"));

    // Il controllo completo resta dopo il riavvio, ma non dopo un'altra scelta o a accesso spento.
    let nuovo = || Server::nuovo(file.clone(), b.dir.join("mcp"), Box::new(App::default())).unwrap();
    riletto.scegli_aperte_completo().unwrap();
    let r = nuovo();
    assert!(r.aperte_completo() && r.aperte() == Invio::Rischio);
    r.scegli_aperte(Invio::Rischio).unwrap();
    assert!(!r.aperte_completo() && !nuovo().aperte_completo());
    r.scegli_aperte_completo().unwrap();
    r.attiva(false).unwrap();
    assert!(!r.aperte_completo() && !nuovo().aperte_completo());
    r.scegli_aperte_completo().unwrap();
    r.scollega_tutto().unwrap();
    assert!(!nuovo().aperte_completo());
}
