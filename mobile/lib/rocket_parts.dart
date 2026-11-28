/// Describes a named section of the Saturn V that the user can learn about.
class RocketPart {
  const RocketPart({
    required this.id,
    required this.name,
    required this.shortDescription,
    required this.details,
    required this.emoji,
    this.highlight = false,
  });

  /// Unique identifier.
  final String id;

  /// Human-readable display name.
  final String name;

  /// One-line summary shown in the list.
  final String shortDescription;

  /// Full educational content shown in the detail sheet.
  final String details;

  /// Emoji used as a visual accent in the UI.
  final String emoji;

  /// Shown with an accent in the list (the IBM built Instrument Unit).
  final bool highlight;
}

/// Saturn V sections, top to bottom. Kept to well documented facts.
const List<RocketPart> kRocketParts = [
  RocketPart(
    id: 'launch_escape_system',
    name: 'Launch Escape System',
    shortDescription: 'Emergency tower that could pull the crew to safety',
    emoji: '🗼',
    details:
        'The tower on the very top held a solid rocket motor. If something '
        'went wrong on the pad or early in flight, it would fire and pull the '
        'Command Module, with the crew inside, away from the rocket so it '
        'could parachute down. On a normal flight it was no longer needed '
        'shortly after the second stage ignited, so it was jettisoned.',
  ),
  RocketPart(
    id: 'command_module',
    name: 'Command Module',
    shortDescription: 'Cabin for three astronauts, the only part to return',
    emoji: '👨‍🚀',
    details:
        'The cone shaped Command Module was home for the three astronauts '
        'for most of the mission. A heat shield on its base protected the crew '
        'during the fiery return through the atmosphere, and parachutes slowed '
        'it for a splashdown in the ocean. It was the only part of the entire '
        'Saturn V stack that came back to Earth.',
  ),
  RocketPart(
    id: 'service_module',
    name: 'Service Module',
    shortDescription: 'Main engine, power and oxygen for the spacecraft',
    emoji: '🔋',
    details:
        'The Service Module carried the spacecraft\'s main engine, which put '
        'Apollo into lunar orbit and fired again to head home. It also held '
        'fuel cells that turned hydrogen and oxygen into electricity, with '
        'drinking water as a by product, plus the crew\'s oxygen supply. It '
        'was released just before reentry.',
  ),
  RocketPart(
    id: 'lunar_module',
    name: 'Lunar Module',
    shortDescription: 'Lander stowed below the spacecraft for launch',
    emoji: '🌕',
    details:
        'During launch the Lunar Module rode folded up inside an adapter '
        'below the Service Module. In lunar orbit two astronauts flew it down '
        'to the surface. It had two stages: the descent stage stayed on the '
        'Moon as a launch platform, and the ascent stage carried the crew '
        'back up to the Command Module.',
  ),
  RocketPart(
    id: 'instrument_unit',
    name: 'Instrument Unit (built by IBM)',
    shortDescription: 'The rocket\'s brain: guidance, navigation and control',
    emoji: '🧠',
    highlight: true,
    details:
        'This thin ring above the third stage was the brain of the Saturn V. '
        'It held the guidance, navigation, control and sequencing equipment '
        'that steered the rocket and told each stage when to fire and '
        'separate. NASA\'s Marshall Space Flight Center designed it, and IBM '
        'was the prime contractor that built it in Huntsville, Alabama, '
        'including the digital computer inside. It flew on every Saturn V.',
  ),
  RocketPart(
    id: 'third_stage',
    name: 'Third Stage (S-IVB)',
    shortDescription: 'One J-2 engine that fired twice',
    emoji: '3️⃣',
    details:
        'The third stage had a single J-2 engine burning liquid hydrogen and '
        'liquid oxygen. It fired once to finish putting Apollo into orbit '
        'around Earth, then shut down. Later it restarted for the burn that '
        'sent the astronauts on their way to the Moon.',
  ),
  RocketPart(
    id: 'second_stage',
    name: 'Second Stage (S-II)',
    shortDescription: 'Five J-2 engines fueled by liquid hydrogen',
    emoji: '2️⃣',
    details:
        'The second stage used five J-2 engines burning liquid hydrogen and '
        'liquid oxygen, a very efficient but extremely cold fuel combination. '
        'It took over after the first stage separated and burned for about '
        'six minutes, carrying the rocket close to orbital speed.',
  ),
  RocketPart(
    id: 'first_stage',
    name: 'First Stage (S-IC)',
    shortDescription: 'Five F-1 engines lifted the rocket off the pad',
    emoji: '1️⃣',
    details:
        'The first stage was the giant at the bottom. Its five F-1 engines '
        'burned kerosene and liquid oxygen and produced about 7.5 million '
        'pounds of thrust at liftoff. It burned for only about two and a half '
        'minutes before separating and falling into the Atlantic Ocean. The '
        'four fins at its base helped keep the rocket stable.',
  ),
];
