// Live leaderboards, as a Carpet (Scarpet) app. It is not deployed by Nix:
// `just leaderboards` copies it to world/scripts and reloads it, so changing a
// board needs neither a rebuild nor a server restart. Carpet loads it again by
// itself whenever the server starts.
//
// Every score is recounted from the player's own stats when they join, and
// moved by Carpet's stat events while they play. For mined and placed boards of
// one block, add it to global_blocks. For any other board, give it a title in
// global_boards, then a line in recount() and one in __on_statistic().

__config() -> {'scope' -> 'global', 'stay_loaded' -> true};

global_boards = {
  'blocks_mined' -> 'Blocks Mined',
  'blocks_placed' -> 'Blocks Placed',
  'playtime_hours' -> 'Playtime (hours)',
  'foot_km' -> 'Distance on Foot (km)'
};

// Blocks with their own <block>_mined and <block>_placed boards.
global_blocks = {
  'obsidian' -> 'Obsidian',
  'blue_ice' -> 'Blue Ice'
};
for(pairs(global_blocks),
  [block, title] = _;
  global_boards:(block + '_mined') = title + ' Mined';
  global_boards:(block + '_placed') = title + ' Placed'
);

// Wading, swimming and climbing are left out on purpose.
global_on_foot = ['walk_one_cm', 'sprint_one_cm', 'crouch_one_cm'];

// There is no "placed" stat, only "used" per item, which for a block's item
// means placing it. These items have a different name than their block.
// Carrots, potatoes and berries are left out: eating one counts as using it.
// The wheat block is only ever placed as seeds.
//
// Only blocks that have an item may be listed: statistic() answers for a block
// without one (wall_torch, say) with the count for air, once per such block.
global_items = {};
for(item_list(), global_items:_ = true);
global_placeable = {};
for(block_list(), if(has(global_items, _), global_placeable:_ = true));
delete(global_placeable, 'air');
delete(global_placeable, 'wheat');
for(['redstone', 'string', 'cocoa_beans', 'wheat_seeds', 'beetroot_seeds',
     'melon_seeds', 'pumpkin_seeds', 'torchflower_seeds', 'pitcher_pod'],
  global_placeable:_ = true
);

// Exact distance per player, since the board only holds whole kilometres.
global_cm = {};

// Scores belong to names, not accounts, so remember each account's last name and
// clear the old one's scores after a rename.
global_names = read_file('names', 'json');
if(global_names == null, global_names = {});

remember(uuid, name) -> (
  old = global_names:uuid;
  if(old != name,
    if(old != null, for(keys(global_boards), scoreboard(_, old, null)));
    global_names:uuid = name;
    write_file('names', 'json', global_names)
  )
);

// Bots spawned with /player. A player's own /player shadow still counts.
is_bot(p) -> (p ~ 'player_type') == 'fake';

stat(p, category, entry) -> (
  value = statistic(p, category, entry);
  if(value == null, 0, value)
);

set_score(board, name, value) ->
  if(scoreboard(board, name) != value, scoreboard(board, name, value));

add_score(board, name, amount) -> (
  current = scoreboard(board, name);
  scoreboard(board, name, if(current == null, 0, current) + amount)
);

update_hours(p) ->
  set_score('playtime_hours', p ~ 'command_name', floor(stat(p, 'custom', 'play_time') / 72000));

update_km(name) ->
  set_score('foot_km', name, floor(global_cm:name / 100000));

recount(p) -> (
  name = p ~ 'command_name';
  remember(p ~ 'uuid', name);
  mined = 0;
  for(block_list(), mined += stat(p, 'mined', _));
  set_score('blocks_mined', name, mined);
  placed = 0;
  for(keys(global_placeable), placed += stat(p, 'used', _));
  set_score('blocks_placed', name, placed);
  for(keys(global_blocks),
    set_score(_ + '_mined', name, stat(p, 'mined', _));
    set_score(_ + '_placed', name, stat(p, 'used', _))
  );
  cm = 0;
  for(global_on_foot, cm += stat(p, 'custom', _));
  global_cm:name = cm;
  update_km(name);
  update_hours(p)
);

__on_start() -> (
  for(pairs(global_boards),
    [board, title] = _;
    if((scoreboard() ~ board) == null, scoreboard_add(board));
    scoreboard_property(board, 'display_name', title)
  );
  for(player('all'), if(!is_bot(_), recount(_)))
);

__on_player_connects(p) -> if(!is_bot(p), recount(p));

__on_statistic(p, category, event, value) -> if(!is_bot(p), (
  name = p ~ 'command_name';
  if(
    category == 'mined',
      add_score('blocks_mined', name, value);
      if(has(global_blocks, event), add_score(event + '_mined', name, value)),
    category == 'used' && has(global_placeable, event),
      add_score('blocks_placed', name, value);
      if(has(global_blocks, event), add_score(event + '_placed', name, value)),
    category == 'custom' && (global_on_foot ~ event) != null && has(global_cm, name),
      global_cm:name += value;
      update_km(name)
  )
));

// Carpet sends no stat events for play time, so look once a minute.
__on_tick() -> if(tick_time() % 1200 == 0,
  for(player('all'), if(!is_bot(_), update_hours(_)))
);
