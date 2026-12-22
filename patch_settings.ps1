$p = "C:\Projekti\CobraTV\lib\main.dart"
$bak = "$p.bak87_ModernSettings"
Copy-Item $p$bak -Force
$l = [System.Collections.Generic.List[string]](Get-Content$p -Encoding UTF8)

$buildIdx = -1
for ($i = 3978; $i -ge 3900; $i--) {
    if ($l[$i] -match "Widget build\(BuildContext context\)") { $buildIdx =$i; break }
}

if ($buildIdx -ge 0) {$newHeader = @(
        "    return PopScope(",
        "      canPop: _selectedSettingsSection == -1,",
        "      onPopInvokedWithResult: (didPop, _) {",
        "        if (!didPop && _selectedSettingsSection != -1) setState(() => _selectedSettingsSection = -1);",
        "      },",
        "      child: Scaffold(",
        "        backgroundColor: const Color(0xFF0A0F1E),",
        "        appBar: AppBar(",
        "          backgroundColor: const Color(0xFF0F172A),",
        "          elevation: 0,",
        "          leading: IconButton(",
        "            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),",
        "            onPressed: () => _selectedSettingsSection != -1 ? setState(() => _selectedSettingsSection = -1) : Navigator.of(context).pop(),",
        "          ),",
        "          title: Text(",
        "            _selectedSettingsSection == -1 ? tr('Postavke', 'Einstellungen', 'Settings', 'Configuración') : (_selectedSettingsSection == 0 ? tr('IPTV lista i EPG', 'IPTV-Liste & EPG', 'IPTV list & EPG', 'Lista IPTV y EPG') : (_selectedSettingsSection == 1 ? tr('TV grupe i kanali', 'TV-Gruppen & Kanäle', 'TV groups & channels', 'Grupos TV y canales') : tr('Grupe filmova i serija', 'Film- & Seriengruppen', 'Movie & series groups', 'Grupos de cine y series'))),",
        "            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),",
        "          ),",
        "        ),",
        "        body: _selectedSettingsSection == -1",
        "            ? ListView(",
        "                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),",
        "                children: [",
        "                  _ModernSettingsRow(icon: Icons.dns_rounded, title: tr('IPTV lista i EPG', 'Anbieter & TV-Guide', 'Providers & TV Guide', 'Proveedores y guía TV'), subtitle: tr('Dodajte, uredite ili testirajte IPTV liste i XMLTV EPG', 'IPTV-Quellen & XMLTV-Feeds verwalten', 'Manage IPTV playlists & XMLTV feeds', 'Gestionar listas IPTV y XMLTV'), autofocus: true, onTap: () => setState(() => _selectedSettingsSection = 0)),",
        "                  const SizedBox(height: 10),",
        "                  _ModernSettingsRow(icon: Icons.grid_view_rounded, title: tr('TV grupe i kanali', 'Sender & TV-Gruppen', 'Channels & TV groups', 'Canales y grupos TV'), subtitle: tr('Sakrijte kanale, favorite i redoslijed grupa', 'Sender ausblenden, favorisieren & ordnen', 'Hide channels, favorites & reorder groups', 'Ocultar canales y ordenar grupos'), onTap: () => setState(() => _selectedSettingsSection = 1)),",
        "                  const SizedBox(height: 10),",
        "                  _ModernSettingsRow(icon: Icons.folder_rounded, title: tr('Grupe filmova i serija', 'Film- & Seriengruppen', 'Movie & series groups', 'Grupos de cine y series'), subtitle: tr('Sakrijte ili preuredite kategorije filmova i serija', 'Film- & VOD-Kategorien verwalten', 'Manage movie & VOD categories', 'Gestionar categorías VOD'), onTap: () => setState(() => _selectedSettingsSection = 2)),",
        "                ],",
        "              )",
        "            : IndexedStack(index: _selectedSettingsSection, children: ["
    )
    $l.RemoveRange(3978, 4015 - 3978)
    $l.InsertRange(3978, [string[]]$newHeader)
    $l.Insert($buildIdx, "  int _selectedSettingsSection = -1;")

    $tileClass = @(
        "",
        "class _ModernSettingsRow extends StatefulWidget {",
        "  final IconData icon; final String title; final String subtitle; final VoidCallback onTap; final bool autofocus;",
        "  const _ModernSettingsRow({required this.icon, required this.title, required this.subtitle, required this.onTap, this.autofocus = false});",
        "  @override State<_ModernSettingsRow> createState() => _ModernSettingsRowState();",
        "}",
        "class _ModernSettingsRowState extends State<_ModernSettingsRow> {",
        "  bool _focused = false;",
        "  @override Widget build(BuildContext context) {",
        "    final bg = _focused ? const Color(0xFF93C5FD) : const Color(0xFF162033);",
        "    final fg = _focused ? const Color(0xFF0F172A) : Colors.white;",
        "    final sub = _focused ? const Color(0xFF1E293B) : const Color(0xFFCBD5E1);",
        "    return Focus(",
        "      autofocus: widget.autofocus,",
        "      onFocusChange: (f) => setState(() => _focused = f),",
        "      onKeyEvent: (_, e) => (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.select || e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.space)) ? (() { widget.onTap(); return KeyEventResult.handled; })() : KeyEventResult.ignored,",
        "      child: InkWell(",
        "        onTap: widget.onTap,",
        "        borderRadius: BorderRadius.circular(14),",
        "        child: AnimatedContainer(",
        "          duration: const Duration(milliseconds: 120),",
        "          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),",
        "          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(14), border: Border.all(color: _focused ? Colors.white : const Color(0xFF26354F), width: _focused ? 1.8 : 1.0)),",
        "          child: Row(children: [Icon(widget.icon, color: _focused ? fg : const Color(0xFF93C5FD), size: 30), const SizedBox(width: 20), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(widget.title, style: TextStyle(color: fg, fontSize: 18, fontWeight: FontWeight.w700)), const SizedBox(height: 4), Text(widget.subtitle, style: TextStyle(color: sub, fontSize: 14))])), Icon(Icons.chevron_right_rounded, color: fg.withValues(alpha: 0.7), size: 28)]),",
        "        ),",
        "      ),",
        "    );",
        "  }",
        "}"
    )
    $l.AddRange([string[]]$tileClass)
    Set-Content -Path $p -Value$l -Encoding UTF8
    Write-Host "OK: Moderni kartični izbornik postavki ubačen!" -ForegroundColor Green
} else {
    Write-Host "Nije pronađen Widget build iznad linije 3979." -ForegroundColor Yellow
}
