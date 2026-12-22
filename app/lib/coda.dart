/// Esegue le scritture una alla volta, nell'ordine in cui arrivano.
///
/// Il ponte con Rust lavora su più thread: due chiamate ravvicinate possono arrivare al server
/// scambiate, per esempio l'Invio prima del comando.
class CodaScritture<T> {
  CodaScritture(this._scrivi);
  final Future<void> Function(T) _scrivi;
  Future<void> _ultima = Future.value();

  void aggiungi(T dato) => _ultima = _ultima.then((_) async {
    try {
      await _scrivi(dato);
    } catch (_) {
      // Canale chiuso: lo segnala già l'evento di chiusura della sessione.
    }
  });
}
