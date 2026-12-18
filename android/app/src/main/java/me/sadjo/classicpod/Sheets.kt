package me.sadjo.classicpod

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import me.sadjo.classicpod.core.AudioStationClient
import me.sadjo.classicpod.core.AudioStationError
import me.sadjo.classicpod.core.SourceKind
import me.sadjo.classicpod.core.SpotifyAuth
import me.sadjo.classicpod.core.tr

// Feuilles de saisie : connexion, ajout d'une connexion, adresse, nom, recherche, Spotify (port de Sheets.swift et
// SpotifyLogin.swift). Le mot de passe DSM n'est jamais conservé (seuls la session et le jeton d'appareil le sont).

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Sheets(model: AppModel) {
    val kind = model.sheet ?: return
    val state = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val close = { if (kind is SheetKind.Login || kind is SheetKind.SpotifyLogin) model.afterLogin = null; model.sheet = null }
    ModalBottomSheet(onDismissRequest = close, sheetState = state) {
        Column(Modifier.fillMaxWidth().imePadding().navigationBarsPadding().verticalScroll(rememberScrollState()).padding(horizontal = 20.dp)
            .padding(bottom = 20.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            when (kind) {
                is SheetKind.Login -> {
                    val c = model.connection(kind.id)
                    if (c?.kind == SourceKind.spotify) SpotifySheet(model, kind.id) else LoginSheet(model, kind.id)
                }
                is SheetKind.SpotifyLogin -> SpotifySheet(model, kind.id)
                is SheetKind.Address -> AddressSheet(model, kind.id)
                is SheetKind.Search -> SearchSheet(model, kind.id)
                is SheetKind.Rename -> RenameSheet(model, kind.id)
                SheetKind.AddConnection -> AddConnectionSheet(model)
            }
        }
    }
}

@Composable
private fun Header(title: String, cancel: String = tr("Annuler"), onCancel: () -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(title, fontSize = 18.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
        TextButton(onClick = onCancel) { Text(cancel) }
    }
}

@Composable
private fun Note(text: String) = Text(text, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun ErrorText(text: String?) { text?.let { Text(it, color = Color(0xFFD32F2F), fontSize = 14.sp) } }

@Composable
private fun Busy(busy: Boolean) { if (busy) Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(28.dp)) } }

/** Identifiant + mot de passe, puis code à 6 chiffres si DSM le demande. */
@Composable
private fun AccountFields(kind: SourceKind, account: String, onAccount: (String) -> Unit, password: String, onPassword: (String) -> Unit,
                          needsOTP: Boolean, otp: String, onOtp: (String) -> Unit, remember: Boolean, onRemember: (Boolean) -> Unit) {
    OutlinedTextField(account, onAccount, Modifier.fillMaxWidth(), label = { Text(if (kind == SourceKind.audioStation) tr("Identifiant DSM") else tr("Identifiant")) },
        singleLine = true, keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Email, imeAction = ImeAction.Next))
    OutlinedTextField(password, onPassword, Modifier.fillMaxWidth(), label = { Text(tr("Mot de passe")) }, singleLine = true,
        visualTransformation = PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password))
    Note(when (kind) {
        SourceKind.audioStation -> tr("Compte DSM ayant accès à Audio Station.")
        SourceKind.subsonic -> tr("Compte du serveur (Navidrome, Airsonic, Gonic…). Le mot de passe, gardé chiffré sur le téléphone, ne circule jamais en clair : un jeton salé est envoyé.")
        SourceKind.jellyfin -> tr("Compte Jellyfin ou Emby. Le mot de passe n'est pas conservé : seul le jeton d'accès est gardé, chiffré.")
        else -> ""
    })
    if (needsOTP) {
        Text(tr("Code de vérification"), fontWeight = FontWeight.SemiBold)
        OutlinedTextField(otp, { onOtp(it.filter(Char::isDigit).take(8)) }, Modifier.fillMaxWidth(), label = { Text(tr("Code à 6 chiffres")) },
            singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.NumberPassword))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(tr("Se souvenir de ce téléphone"), Modifier.weight(1f))
            Switch(remember, onRemember)
        }
        Note(tr("« Se souvenir » : DSM délivre un jeton d'appareil, le code ne sera plus demandé sur ce téléphone."))
    }
}

/** Connexion (ou reconnexion) d'une connexion existante. */
@Composable
private fun LoginSheet(model: AppModel, id: String) {
    val c = model.connection(id) ?: return
    val scope = rememberCoroutineScope()
    var account by remember { mutableStateOf(c.config.account) }
    var password by remember { mutableStateOf("") }
    var otp by remember { mutableStateOf("") }
    var needsOTP by remember { mutableStateOf(false) }
    var rememberDevice by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    Header(c.name) { model.afterLogin = null; model.sheet = null }
    Note(tr("Serveur : {0}", shortURL(c.config.url)))
    AccountFields(c.kind, account, { account = it }, password, { password = it }, needsOTP, otp, { otp = it }, rememberDevice, { rememberDevice = it })
    ErrorText(message)
    Busy(busy)
    Button(onClick = {
        busy = true; message = null
        scope.launch {
            try {
                if (c.kind == SourceKind.audioStation) model.loginAudioStation(c, account.trim(), password, if (needsOTP) otp else null, rememberDevice)
                else model.loginServer(c, account.trim(), password)
            } catch (e: AudioStationError.OtpRequired) { needsOTP = true }
            catch (e: Exception) { message = e.message ?: e.toString() }
            busy = false
        }
    }, enabled = !busy && account.isNotBlank() && password.isNotEmpty() && (!needsOTP || otp.length >= 6), modifier = Modifier.fillMaxWidth()) {
        Text(if (needsOTP) tr("Valider") else tr("Se connecter"))
    }
}

/** Ajout d'une connexion : choix du type, puis nom, adresse et identifiants, testés avant l'enregistrement. */
@Composable
private fun AddConnectionSheet(model: AppModel) {
    val scope = rememberCoroutineScope()
    var kind by remember { mutableStateOf<SourceKind?>(null) }
    var name by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var account by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var otp by remember { mutableStateOf("") }
    var needsOTP by remember { mutableStateOf(false) }
    var rememberDevice by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    // Spotify : proposé dès que Spotify accorde l'accès Business (SpotifyAuth.BUSINESS_ACCESS).
    val available = listOf(SourceKind.audioStation, SourceKind.subsonic, SourceKind.jellyfin) +
        (if (SpotifyAuth.BUSINESS_ACCESS) listOf(SourceKind.spotify) else emptyList()) +
        // « Mes fichiers » : une seule (créée aussi au premier import).
        (if (model.localConnection() == null) listOf(SourceKind.local) else emptyList())

    val k = kind
    if (k == null) {
        Header(tr("Ajouter une connexion")) { model.sheet = null }
        Text(tr("Type de connexion"), fontWeight = FontWeight.SemiBold)
        for (t in available) {
            Row(Modifier.fillMaxWidth().clickable {
                if (t == SourceKind.spotify) { model.sheet = SheetKind.SpotifyLogin(null); return@clickable }
                if (t == SourceKind.local) {
                    model.sheet = null
                    val c = model.ensureLocalConnection()
                    model.show(tr("« {0} » ajoutée à l'accueil", c.name))
                    model.openLocal(c)
                    return@clickable
                }
                kind = t
                name = when (t) { SourceKind.audioStation -> "Synology Audio"; SourceKind.subsonic -> "Navidrome"; SourceKind.jellyfin -> "Jellyfin"; else -> t.label }
            }.padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                MenuIconView(MenuIcon.Source(t), MaterialTheme.colorScheme.onSurface, MaterialTheme.colorScheme.surface, Modifier.size(24.dp))
                Spacer(Modifier.size(12.dp))
                Text(t.label, Modifier.weight(1f), fontSize = 16.sp)
                Text("›", color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            HorizontalDivider()
        }
        Note(tr("Plusieurs connexions du même type sont possibles (ex. deux NAS)."))
        return
    }
    Header(k.label, cancel = tr("Types")) { kind = null; needsOTP = false; message = null }
    OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text(tr("Nom affiché")) }, singleLine = true)
    OutlinedTextField(address, { address = it }, Modifier.fillMaxWidth(), singleLine = true,
        label = { Text(tr("Adresse")) },
        placeholder = { Text(when (k) { SourceKind.audioStation -> "https://audio.exemple.fr"; SourceKind.jellyfin -> "https://jellyfin.exemple.fr"; else -> "https://musique.exemple.fr" }) },
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri, imeAction = ImeAction.Next))
    Note(tr("https:// est ajouté si besoin ; http:// seulement sur le réseau local (ex. http://192.168.0.10:5000)."))
    AccountFields(k, account, { account = it }, password, { password = it }, needsOTP, otp, { otp = it }, rememberDevice, { rememberDevice = it })
    ErrorText(message)
    Busy(busy)
    Button(onClick = {
        val url = AudioStationClient.normalize(address)
        if (url == null) { message = tr("Adresse invalide (http:// n'est accepté que pour une adresse locale)."); return@Button }
        busy = true; message = null
        scope.launch {
            try {
                if (k == SourceKind.audioStation) model.createAudioStation(name, url, account.trim(), password, if (needsOTP) otp else null, rememberDevice)
                else model.createServer(k, name, url, account.trim(), password)
            } catch (e: AudioStationError.OtpRequired) { needsOTP = true }
            catch (e: Exception) { message = e.message ?: e.toString() }
            busy = false
        }
    }, enabled = !busy && name.isNotBlank() && address.isNotBlank() && account.isNotBlank() && password.isNotEmpty() && (!needsOTP || otp.length >= 6),
        modifier = Modifier.fillMaxWidth()) { Text(if (needsOTP) tr("Valider") else tr("Tester et enregistrer")) }
}

/** Modification de l'adresse d'une connexion : normalisation, vérification, puis reconnexion si elle change. */
@Composable
private fun AddressSheet(model: AppModel, id: String) {
    val c = model.connection(id) ?: return
    val scope = rememberCoroutineScope()
    var text by remember { mutableStateOf(c.config.url) }
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    Header(tr("Adresse")) { model.sheet = null }
    OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), singleLine = true, placeholder = { Text("https://audio.exemple.fr") },
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = KeyboardType.Uri))
    Note(tr("https:// est ajouté si besoin ; http:// seulement sur le réseau local. Si l'adresse change, reconnexion demandée."))
    ErrorText(message)
    Busy(busy)
    Button(onClick = {
        val url = AudioStationClient.normalize(text)
        if (url == null) { message = tr("Adresse invalide (http:// n'est accepté que pour une adresse locale)."); return@Button }
        busy = true; message = null
        scope.launch {
            try { model.setAddress(c, url) } catch (e: Exception) { message = tr("Adresse injoignable : {0}", e.message ?: e) }
            busy = false
        }
    }, enabled = !busy, modifier = Modifier.fillMaxWidth()) { Text(tr("Enregistrer")) }
}

/** Nom affiché d'une connexion. */
@Composable
private fun RenameSheet(model: AppModel, id: String) {
    val c = model.connection(id) ?: return
    var text by remember { mutableStateOf(c.name) }
    Header(tr("Nom de la connexion")) { model.sheet = null }
    OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth(), singleLine = true, label = { Text(tr("Nom")) },
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done), keyboardActions = KeyboardActions(onDone = { model.rename(c, text) }))
    Button(onClick = { model.rename(c, text) }, enabled = text.isNotBlank(), modifier = Modifier.fillMaxWidth()) { Text(tr("OK")) }
}

/** Recherche dans une connexion (clavier du téléphone). */
@Composable
private fun SearchSheet(model: AppModel, id: String) {
    val c = model.connection(id) ?: return
    var text by remember { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val go = {
        val k = text.trim()
        if (k.isNotEmpty()) { model.sheet = null; model.push(model.searchResultsScreen(c, k)) }
    }
    Header(tr("Rechercher dans « {0} »", c.name)) { model.sheet = null }
    OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth().focusRequester(focus), singleLine = true, label = { Text(tr("Artiste, album, titre")) },
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Search), keyboardActions = KeyboardActions(onSearch = { go() }))
    Button(onClick = go, enabled = text.isNotBlank(), modifier = Modifier.fillMaxWidth()) { Text(tr("Chercher")) }
}

/** Connexion à Spotify : page de connexion de Spotify dans le navigateur, code + PKCE, jeton gardé chiffré. */
@Composable
private fun SpotifySheet(model: AppModel, id: String?) {
    val bundled = SpotifyAuth.bundledClientID
    var clientID by remember { mutableStateOf(bundled ?: model.connection(id)?.config?.clientID ?: "") }
    Header("Spotify") { model.afterLogin = null; model.sheet = null }
    if (bundled == null) {
        OutlinedTextField(clientID, { clientID = it.trim() }, Modifier.fillMaxWidth(), singleLine = true, label = { Text("Client ID") },
            textStyle = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace),
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false))
        Note(tr("Une fois : sur developer.spotify.com → Dashboard → Create app. Redirect URI : {0} (exactement), API : Web API et Android, paquet Android : {1}. Copiez ici le « Client ID » (pas de secret nécessaire).",
                SpotifyAuth.REDIRECT_URI, model.context.packageName))
    }
    Text(tr("La page de connexion de Spotify s'ouvre ; acceptez l'accès à votre bibliothèque et à la commande de la lecture."))
    Note(tr("La lecture se fait dans l'app Spotify, pilotée par ClassicPod : compte Premium requis, app Spotify installée."))
    Button(onClick = { model.sheet = null; model.startSpotifyLogin(clientID, id) }, enabled = clientID.length >= 20,
        modifier = Modifier.fillMaxWidth()) { Text(tr("Se connecter à Spotify")) }
}
