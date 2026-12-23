//! Ponte tra un client MCP (stdio) e OpenSessionForge. Lo avvia il client, per esempio con
//! `claude mcp add opensessionforge -- <percorso di osf-mcp>`.

fn main() {
    let Some(cartella) = osf_mcp::cartella() else {
        eprintln!("osf-mcp: cartella dei dati dell'utente non trovata");
        std::process::exit(1);
    };
    if let Err(e) = osf_mcp::ponte::servi(std::io::stdin().lock(), std::io::stdout(), &cartella) {
        eprintln!("osf-mcp: {e}");
        std::process::exit(1);
    }
    std::thread::sleep(osf_mcp::ponte::CONGEDO);
}
