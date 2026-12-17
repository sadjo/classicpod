#if os(iOS)
import Foundation
import ClassicPodCore

/// Icône affichée à droite du titre d'une ligne de liste. Les fonctions ci-dessous sont appelées pendant l'affichage :
/// elles ne doivent rien modifier (sinon l'affichage se relance sans fin).
enum RowMark: Hashable { case explicit, favorite, phone, pending, nas }

extension AppModel {
    func isFavorite(_ c: Connection, album: AlbumItem) -> Bool {
        favorites.contains { $0.connectionID == c.id && $0.itemKey == "album|" + album.id.key }
    }
    func isFavorite(_ c: Connection, playlist: PlaylistItem) -> Bool {
        favorites.contains { $0.connectionID == c.id && $0.itemKey == "playlist|" + playlist.id.key }
    }

    /// Album : favori, gardé sur l'iPhone, présent sur le NAS (Deezer, édition perso).
    func marks(_ c: Connection, album al: AlbumItem) -> [RowMark] {
        var m: [RowMark] = []
        if isFavorite(c, album: al) { m.append(.favorite) }
        if offline.hasGroup(al.id, kind: .album, title: al.displayTitle) { m.append(.phone) }
        if onNAS(c, "album", al.id.raw) { m.append(.nas) }
        return m
    }

    func marks(_ c: Connection, playlist p: PlaylistItem) -> [RowMark] {
        var m: [RowMark] = []
        if isFavorite(c, playlist: p) { m.append(.favorite) }
        if offline.hasGroup(p.id, kind: .playlist, title: p.name) { m.append(.phone) }
        if onNAS(c, "playlist", p.id.raw) { m.append(.nas) }
        return m
    }

    /// Titre gardé sur l'iPhone, ou en attente de téléchargement.
    func marks(_ t: Track) -> [RowMark] {
        (t.explicit == true ? [.explicit] : []) + (offline.isKept(t) ? [.phone] : (offline.isWanted(t) ? [.pending] : []))
    }

    private func onNAS(_ c: Connection, _ type: String, _ raw: String) -> Bool {
        return false
    }

}
#endif
