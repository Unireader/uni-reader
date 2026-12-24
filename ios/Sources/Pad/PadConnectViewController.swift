import Combine
import UIKit
import UniCore

/// 选一台 Mac 当它的输入板：局域网里找到的、以前连过的；没配过的扫 Mac 上的二维码，或粘贴那条地址。
@MainActor
final class PadConnectViewController: UITableViewController {
    private struct Row { var name: String; var detail: String; var target: PadPairing.Target?; var known: KnownMacs.Mac? }

    private let discovery = ServerDiscovery(type: ServerDiscovery.macType)
    private var rows: [Row] = []
    private var bag = Set<AnyCancellable>()

    init() {
        super.init(style: .insetGrouped)
        title = L("Write on Your Mac")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 不支持") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        discovery.$found.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.rebuild() }.store(in: &bag)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        discovery.start()
        rebuild()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        discovery.stop()
    }

    /// 公告里的指纹对得上本机存的哪个配对码，就是哪台（地址换过也认得）；对不上的要扫码。
    private func rebuild() {
        var known = KnownMacs.all
        rows = discovery.found.map { f in
            let url = f.address.flatMap(URLComponents.init(string:))
            let at = (host: url?.host ?? "", port: UInt16(url?.port ?? Int(PadPairing.defaultPort)))
            if let k = known.first(where: { $0.id == f.fingerprint }) {
                known.removeAll { $0.id == k.id }
                let host = at.host.isEmpty ? k.host : at.host, port = at.host.isEmpty ? k.port : at.port
                return Row(name: f.name, detail: L("On this network"), target: KnownMacs.token(k).map { .init(host: host, port: port, token: $0) }, known: k)
            }
            return Row(name: f.name, detail: L("Not paired yet. Scan the code on the Mac."), target: nil, known: nil)
        } + known.map { k in
            Row(name: k.name, detail: k.host, target: KnownMacs.token(k).map { .init(host: k.host, port: k.port, token: $0) }, known: k)
        }
        tableView.reloadData()
    }

    // MARK: 表格

    override func numberOfSections(in t: UITableView) -> Int { 2 }
    override func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { s == 0 ? max(1, rows.count) : 2 }
    override func tableView(_ t: UITableView, titleForFooterInSection s: Int) -> String? {
        s == 0 ? nil : L("On the Mac, click the pad button in the UniReader toolbar to show the code.")
    }

    override func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "row", for: ip)
        var c = UIListContentConfiguration.subtitleCell()
        c.secondaryTextProperties.color = .label
        cell.accessoryType = .none
        if ip.section == 1 {
            c.text = ip.row == 0 ? L("Scan Code") : L("Enter Address…")
            c.image = UIImage(systemName: ip.row == 0 ? "qrcode.viewfinder" : "keyboard")
        } else if rows.isEmpty {
            c.text = L("Looking for Macs…")
        } else {
            let r = rows[ip.row]
            c.text = r.name
            c.secondaryText = r.detail
            c.image = UIImage(systemName: "macbook")
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = c
        return cell
    }

    override func tableView(_ t: UITableView, shouldHighlightRowAt ip: IndexPath) -> Bool { ip.section == 1 || !rows.isEmpty }

    override func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        if ip.section == 1 {
            ip.row == 0 ? scan() : enter()
        } else if let target = rows[ip.row].target {
            open(target, name: rows[ip.row].name)
        } else {
            scan()
        }
    }

    override func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        guard ip.section == 0, rows.indices.contains(ip.row), let k = rows[ip.row].known else { return nil }
        return .init(actions: [UIContextualAction(style: .destructive, title: L("Forget")) { [weak self] _, _, done in
            KnownMacs.forget(k)
            self?.rebuild()
            done(true)
        }])
    }

    // MARK: 配对

    private func scan() {
        let vc = CodeScanViewController { [weak self] text in
            guard let t = PadPairing.parse(text) else { return false }
            self?.navigationController?.popViewController(animated: false)
            self?.open(t, name: t.host)
            return true
        }
        navigationController?.pushViewController(vc, animated: true)
    }

    private func enter() {
        Alerts.ask(L("Enter Address…"), message: L("Copy the address from the pad panel on the Mac."), placeholder: "http://…:8770/?token=…", keyboard: .URL, ok: L("Connect"), in: self) { [weak self] text in
            guard let self else { return }
            guard let t = PadPairing.parse(text) else { Alerts.tell(L("This isn’t a pairing address."), in: self); return }
            self.open(t, name: t.host)
        }
    }

    private func open(_ t: PadPairing.Target, name: String) {
        let pad = PadViewController(target: t, name: name)
        pad.onFirstConnect = { [weak self] in
            KnownMacs.remember(t, name: name)
            Task { await self?.learnName(t) }
        }
        pad.onRejected = { [weak self, weak pad] in
            pad?.close()
            self?.dismiss(animated: true) { Alerts.tell(L("The pairing code on the Mac has changed. Scan it again."), in: self) }
        }
        let nav = UINavigationController(rootViewController: pad)
        nav.modalPresentationStyle = .fullScreen
        present(nav, animated: true)
    }

    /// 扫码 / 填地址连上的只有 IP：问一句它叫什么，列表里好认。
    private func learnName(_ t: PadPairing.Target) async {
        guard let u = URL(string: "http://\(t.host):\(t.port)/info"), let (d, _) = try? await URLSession.shared.data(from: u),
              let name = (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["name"] as? String, !name.isEmpty else { return }
        KnownMacs.remember(t, name: name)
        rebuild()
    }
}
