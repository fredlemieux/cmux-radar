internal import RadarUI

/// What a card can ask the store to do, wired to `tap` (answers) and `noteResized` (layout).
extension RadarStore {
    var actions: SessionActions {
        SessionActions(
            reply: { [weak self] id, text in self?.tap(.reply(text), on: id) },
            pick: { [weak self] id, option in self?.tap(.pick(option.index), on: id) },
            allow: { [weak self] id in self?.tap(.allow, on: id) },
            always: { [weak self] id in self?.tap(.always, on: id) },
            deny: { [weak self] id in self?.tap(.deny, on: id) },
            jump: { [weak self] id in self?.tap(.jump, on: id) },
            resized: { [weak self] id in self?.noteResized(id) },
        )
    }
}
