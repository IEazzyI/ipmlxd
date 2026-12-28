#pragma once
// Support generated Swift scenes without relying on a compiled nib.
static NSString *IBCellRuntime(){
    return [NSString stringWithUTF8String:R"IPM(
@MainActor private final class IPMTable: UITableView, UITableViewDataSource {
    var titles: [(String?, String?)] = []
    var rows: [[UITableViewCell]] = []
    private var factories: [String: () -> UITableViewCell] = [:]
    func section(_ header: String?, _ footer: String?) {
        titles.append((header, footer))
        rows.append([])
    }
    func appendRow(_ cell: UITableViewCell) {
        if rows.isEmpty { section(nil, nil) }
        rows[rows.count-1].append(cell)
    }
    func prototype(_ id: String, make: @escaping () -> UITableViewCell) { factories[id] = make }
    override func dequeueReusableCell(withIdentifier id: String) -> UITableViewCell? {
        super.dequeueReusableCell(withIdentifier: id) ?? factories[id]?()
    }
    override func dequeueReusableCell(withIdentifier id: String, for indexPath: IndexPath) -> UITableViewCell {
        if let make = factories[id] { return super.dequeueReusableCell(withIdentifier: id) ?? make() }
        return super.dequeueReusableCell(withIdentifier: id, for: indexPath)
    }
    func numberOfSections(in tableView: UITableView) -> Int { rows.count }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { rows[section].count }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { rows[indexPath.section][indexPath.row] }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? { titles[section].0 }
    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? { titles[section].1 }
}
@MainActor private final class IPMGrid: UICollectionView {
    private var builders: [String: (UICollectionViewCell) -> Void] = [:]
    private let configured = NSHashTable<UICollectionViewCell>.weakObjects()
    func prototype(_ id: String, type: UICollectionViewCell.Type, configure: @escaping (UICollectionViewCell) -> Void) {
        register(type, forCellWithReuseIdentifier: id)
        builders[id] = configure
    }
    override func dequeueReusableCell(withReuseIdentifier id: String, for indexPath: IndexPath) -> UICollectionViewCell {
        let cell = super.dequeueReusableCell(withReuseIdentifier: id, for: indexPath)
        if let configure = builders[id], !configured.contains(cell) {
            configure(cell)
            configured.add(cell)
        }
        return cell
    }
}
)IPM"];
}
