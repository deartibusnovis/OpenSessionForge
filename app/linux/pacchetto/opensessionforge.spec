# Lo usa tool/rilascio.sh, che compila l'app e ne prepara i file in %{radice}: qui si impacchetta soltanto.
# Funziona anche con l'rpmbuild di Ubuntu, quindi niente macro di Fedora.
%global cartella /usr/lib/opensessionforge
%global id dev.opensessionforge.osf_app

# Le librerie dentro la cartella dell'app sono solo sue: ne' offerte ad altri pacchetti ne' cercate fuori.
%global __provides_exclude_from ^%{cartella}/.*$
%global __requires_exclude ^lib(app|flutter_linux_gtk|file_selector_linux_plugin|osf_bridge)\\.so
# I binari arrivano pronti: niente strip, pacchetti di debug o collegamenti per build-id.
%global debug_package %{nil}
%global _build_id_links none
%global __os_install_post %{nil}

Name:           opensessionforge
Version:        %{versione}
Release:        %{rilascio}
Summary:        SSH, SFTP and RDP connection manager with inheritable profiles
Summary(it):    Gestore di connessioni SSH, SFTP e RDP con profili ereditabili
License:        Apache-2.0
URL:            https://github.com/deartibusnovis/OpenSessionForge
ExclusiveArch:  x86_64
# fc-list, per la scelta dei caratteri.
Requires:       fontconfig
Requires:       hicolor-icon-theme
# Flutter le carica all'avvio e rpm non le trova da se': senza GLES l'app si chiude subito.
Requires:       libglvnd-egl
Requires:       libglvnd-gles
# Aggiornamento dall'app: la richiesta di password e chi installa.
Requires:       /usr/bin/pkexec
Requires:       /usr/bin/dnf

%description
Open source connection manager for SSH, SFTP and RDP. Folders pass profiles, ports and other
properties down to the sessions they contain, and Xshell 8 sessions can be imported.

%description -l it
Gestore di connessioni open source per SSH, SFTP e RDP. Le cartelle passano profili, porte e altre
proprietà alle sessioni che contengono, e si importano le sessioni di Xshell 8.

%install
cp -a %{radice}/. %{buildroot}/

%files
%{cartella}
/usr/bin/opensessionforge
/usr/share/applications/%{id}.desktop
/usr/share/polkit-1/actions/dev.opensessionforge.aggiorna.policy
/usr/share/icons/hicolor/*/apps/%{id}.*
%doc /usr/share/doc/opensessionforge
%license /usr/share/licenses/opensessionforge
