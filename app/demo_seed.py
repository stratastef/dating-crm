"""Demo data: made-up matches, chats, drafts, swipes and settings for one account, so every screen has something
to show in a demo. Nothing here is a real person.

`python -m app.demo_seed <user_id>` adds it, `python -m app.demo_seed <user_id> --remove` takes it away again, and `--swipes` refills only the Swipe tab.
Every seeded card and swipe profile has an ID starting with `demo-`, which is how `--remove` finds them; deleting a
card also deletes its messages, drafts, reads, photos and audit log entries.

The chats are on Hinge and Bumble, which have no connector: their drafts offer Copy, so trying them out never
reaches a dating app. Autonomy is set to copilot, so the worker sends and swipes nothing on its own.
"""

import json
import sys
from datetime import UTC, datetime, timedelta

from sqlalchemy import Connection, create_engine, text

from app.cards import store_profile
from app.db import database_url

PREFIX = "demo-"


# Free stock photos from Unsplash (Unsplash License), served from its image CDN, which crops and sizes them. Each
# profile opens on a portrait of one made-up person, then a candid shot with people and an everyday scene, as real
# profiles mix them. The
# people are models in stock photos, never dating-app users.
_UNSPLASH = "https://images.unsplash.com/photo-{}?auto=format&fit=crop&q=80&w={}&h={}"
_FACES = {
    # Matches.
    "maya": "1580489944761-15a19d654956", "jordan": "1786555937872-66bf2c2bc4f3",
    "priya": "1772989665252-7cb41ae759cc", "alex": "1614204424926-196a80bf0be8",
    "sam": "1544005313-94ddf0286df2", "riley": "1762438473679-0a6a4de908b3",
    "casey": "1557053910-d9eadeed1c58", "taylor": "1573497019940-1c28c88b4f3e",
    "jamie": "1531123897727-8f129e1688ce", "morgan": "1553514029-1318c9127859",
    # Swipe profiles.
    "ava": "1573496359142-b8d87734a5a2", "noah": "1506794778202-cad84cf45f1d",
    "lena": "1759906219433-44fe183acf41", "zoe": "1546961329-78bef0414d7c",
    "eli": "1522556189639-b150ed9c4330", "nina": "1777398560875-9d9711c7fcdb",
    "omar": "1507003211169-0a1dd7228f2d", "kira": "1674932668403-33398b81c92f",
    "theo": "1633367583895-08545d733dfe", "ivy": "1612203304476-2ed23c55b5b9",
    "maren": "1704054006064-2c5b922e7a1e", "dani": "1696607588244-6e7f3490b869",
    "jules": "1675705444858-97005ce93298", "rosa": "1613477757159-7fbb73011611",
    "hana": "1690444963408-9573a17a8058", "beth": "1494790108377-be9c29b29330",
    "mila": "1554151228-14d9def656e4", "sage": "1679611978819-f10168367155",
    "tess": "1489424731084-a5d8b219a5bb", "cleo": "1604072366595-e75dc92d6bdc",
}
# Candid shots with people in them: friends, hikes, cafés, travel, dogs, cooking. Each profile gets one.
_PEOPLE = [
    "1582298538104-fe2e74c27f59", "1772724317813-c7aec42c9d26", "1644945581764-66b9e8ed4893",
    "1584721639492-b7635de6c508", "1607748862156-7c548e7e98f4", "1629185752152-fe65698ddee4",
    "1786579372623-b8a42ef65dac", "1597120590849-a1d5a743d155", "1550960955-5e64561a0a80",
    "1581065112742-eb9b90ecf0a3", "1550960955-54f69f45a89c", "1591132412172-1c47c83274fa",
    "1676573313202-19cbb530329a", "1683442005754-5ccf6fa1e6dd", "1578297691829-2b113492d4c8",
    "1527631746610-bca00a040d60", "1520466809213-7b9a56adcd45", "1787948204914-be329e3e20f3",
    "1500815845799-7748ca339f27", "1532675432006-329c6fed7045", "1500259783852-0ca9ce8a64dc",
    "1632498301446-5f78baad40d0", "1542583479-28899e4763ea", "1601758176559-76c75ead317a",
    "1509733904818-5e7d5e805fc3", "1511623955313-1e08bc4eaefe", "1577175826207-5052ccbf89e8",
    "1542578951838-47d40e8b4f0d", "1613698990417-6199cfaf3664", "1625631980683-825234bfb7d5",
    "1773332585861-72cf1558a6fc", "1556908289-84da46520347", "1606787364406-a3cdf06c6d0c",
    "1556910638-6cdac31d44dc", "1785679380793-9f78488d433a", "1699730148588-42aabafe9c72",
]
# Everyday shots: trails, coffee, dogs, lakes, streets, beaches, food.
_SCENES = [
    "1501554728187-ce583db33af7", "1562593028-1fe2d15bde36", "1762375212814-21dfcb0bfb38",
    "1631635490744-229e551afade", "1621960531176-9e4894d9adf8", "1788204750241-a7646b1d4aa7",
    "1597120590849-a1d5a743d155", "1598493139190-2f76d4ae7ac7", "1610632380989-680fe40816c6",
    "1511920170033-f8396924c348", "1787099812023-c9636ca620dc", "1512568400610-62da28bc8a13",
    "1514432324607-a09d9b4aefdd", "1559496417-e7f25cb247f3", "1533776992670-a72f4c28235e",
    "1595434091143-b375ced5fe5c", "1530281700549-e82e7bf110d6", "1552053831-71594a27632d",
    "1763718170991-baa67106743b", "1503256207526-0d5d80fa2f47", "1596492784531-6e6eb5ea9993",
    "1791862634202-8bcb1b4bfbcd", "1588943211346-0908a1fb0b01", "1518020382113-a7e8fc38eac9",
    "1594175268654-e60bea6c037c", "1596003903067-bf5762ad5c19", "1439853949127-fa647821eba0",
    "1600298882438-de4298571be4", "1608953029601-7a6e5e7fd548", "1464852045489-bccb7d17fe39",
    "1572204292164-b35ba943fca7", "1546636889-ba9fdd63583e", "1617121346253-43ef95179ac9",
    "1785018489655-95eaf702196c", "1513682121497-80211f36a7d3", "1543872084-c7bd3822856f",
]


def _photo(photo_id: str) -> str:
    return _UNSPLASH.format(photo_id, 600, 800)


def _wide_photo(photo_id: str) -> str:
    return _UNSPLASH.format(photo_id, 1200, 675)


def _pick(pool: list[str], key: str, n: int = 0) -> str:
    """A stable pick from `pool` for a profile: different profiles mostly get different ones."""
    return pool[(list(_FACES).index(key) * 2 + n) % len(pool)]


# Short public sample clips (CC0 and sample files), standing in for the profile videos some people post.
VIDEOS = [
    "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4",
    "https://www.w3schools.com/html/mov_bbb.mp4",
]
# The matches and swipe profiles with a video, and which clip.
_VIDEO_OF = {"maya": 0, "priya": 1, "casey": 0, "jamie": 1, "ava": 0, "lena": 1, "maren": 1, "hana": 0}


def _media(key: str, wide: bool) -> list[str]:
    """A profile's photos and video, as the dating apps mix them: a portrait, a candid shot and a scene, a video second when the
    profile has one, and a wide photo last for matches. The first is always a photo: it is the face in a row."""
    media = [_photo(_FACES[key]), _photo(_pick(_PEOPLE, key)), _photo(_pick(_SCENES, key))]
    if key in _VIDEO_OF:
        media.insert(1, VIDEOS[_VIDEO_OF[key]])
    return media + ([_wide_photo(_pick(_SCENES, key, 1))] if wide else [])


# Each card: (key, name, app, stage, age of the card in days, fields, messages as (sender, body, hours ago)).
CARDS = [
    (
        "maya",
        "Maya",
        "hinge",
        "chatting",
        4,
        {"topic": "Climbing, and her dog Pickle", "next_action": "Suggest the climbing gym"},
        [
            ("them", "Okay your bouldering photo is either very brave or very staged", 50),
            ("me", "Staged would mean I planned it. I just fell slower than usual", 49),
            ("them", "Ha! I climb at Crux most Sundays. Pickle comes and judges everyone", 26),
            ("me", "A dog who judges climbers is the best kind of dog", 25),
            ("them", "She's very strict. So are you any good or just photogenic?", 2),
        ],
    ),
    (
        "jordan",
        "Jordan",
        "bumble",
        "matched",
        1,
        {"topic": "Just matched"},
        [],
    ),
    (
        "priya",
        "Priya",
        "hinge",
        "chatting",
        6,
        {"topic": "Travel, Lisbon"},
        [
            ("me", "Your Lisbon photo is making me want to book a flight right now", 30),
            ("them", "Do it, the pastel de nata alone is worth it", 28),
            ("me", "Bold claim. I'd need a local guide to verify it", 27),
            ("them", "Wait, these replies are really fast and polished. Am I talking to an AI?", 1),
        ],
    ),
    (
        "alex",
        "Alex",
        "tinder",
        "number_swapped",
        12,
        {"topic": "Live music", "next_action": "Text about the Friday show"},
        [
            ("them", "Have you been to the Palomino yet?", 200),
            ("me", "Not yet, is it good?", 199),
            ("them", "Best small venue in town. Here's my number, text me 403-555-0142", 150),
            ("me", "Saved. I'll text you this week", 149),
        ],
    ),
    (
        "sam",
        "Sam",
        "hinge",
        "date_set",
        9,
        {"topic": "Cocktails, board games", "next_action": "Drinks Thursday 7pm at Proof", "due_date": 3},
        [
            ("me", "Want to settle the Catan debate in person?", 72),
            ("them", "Only if loser buys the second round", 70),
            ("me", "Deal. Thursday at 7, Proof?", 69),
            ("them", "See you there", 68),
        ],
    ),
    (
        "riley",
        "Riley",
        "bumble",
        "dated",
        20,
        {"topic": "Hiking", "date_rating": 4, "date_note": "Great walk along the river, easy conversation"},
        [
            ("them", "Thanks for today, that was really fun", 96),
            ("me", "Same here. Next time you pick the trail", 95),
        ],
    ),
    (
        "casey",
        "Casey",
        "hinge",
        "seeing_them",
        45,
        {"topic": "Cooking together", "date_rating": 5, "date_note": "Dinner, then two hours talking at the bar"},
        [
            ("them", "Still thinking about that ramen", 120),
            ("me", "Round two on Saturday?", 119),
            ("them", "Obviously", 118),
        ],
    ),
    (
        "taylor",
        "Taylor",
        "tinder",
        "chatting",
        14,
        {"topic": "Photography", "stalled": 4},
        [
            ("them", "I shoot mostly film, it's an expensive habit", 140),
            ("me", "What camera? I've been eyeing a Pentax", 130),
        ],
    ),
    (
        "jamie",
        "Jamie",
        "bumble",
        "chatting",
        3,
        {"topic": "Coffee snobs"},
        [
            ("them", "Pour over or espresso? This decides everything", 20),
            ("me", "Pour over on weekends, espresso when I'm late", 19),
            ("them", "Acceptable. Where's your go-to spot?", 6),
        ],
    ),
    (
        "morgan",
        "Morgan",
        "bumble",
        "archived",
        30,
        {"topic": "Went quiet"},
        [("me", "Hope your week's going well!", 500)],
    ),
]

# Drafts: (card key, kind, status, text, fields).
DRAFTS = [
    (
        "maya",
        "reply",
        "pending",
        "Good enough to keep up, not good enough to impress Pickle. Want to test that at Crux this Sunday?",
        {"hot_lead": True, "timing_reason": "She just replied: answer while the chat is warm."},
    ),
    (
        "jordan",
        "opener",
        "pending",
        "Your profile says you make the best lasagna in Calgary. I'm going to need evidence",
        {"send_at_hours": 14, "timing_reason": "Openers do best in the evening; it holds until 7 PM."},
    ),
    (
        "jamie",
        "reply",
        "copied",
        "Monogram on 4th. If you have a better one I'll accept the challenge",
        {"copied_hours": 1},
    ),
    (
        "taylor",
        "reply",
        "pending",
        "Still thinking about that film camera. Did you ever shoot the Pentax, or are you team Canon forever?",
        {"guardrail": ["overpromise"]},
    ),
]

READS = {
    "maya": [
        ("texting_style", "Short, teasing messages, quick replies", "Replies within an hour with one-liners", 0.8),
        ("interests", "Bouldering, dogs", "Climbs at Crux on Sundays with her dog Pickle", 0.9),
        ("tone", "Playful", "Teases about the staged photo", 0.75),
        ("photos", "Outdoors, active, dog in most photos", "Profile photos", 0.7),
    ],
    "priya": [
        ("interests", "Travel, food", "Talks about Lisbon and pastries", 0.85),
        ("values", "Honesty", "Asked directly whether she's talking to an AI", 0.6),
    ],
    "sam": [("interests", "Board games, cocktails", "The Catan debate", 0.9)],
}

# What each match's dating app shows (`MatchProfile` in app/cards.py), for the full profile on the phone.
_FACTS = {"facts": [], "prompts": []}
PROFILES: dict[str, dict] = {
    "maya": {
        "bio": "Climber, dog mom to Pickle, pad see ew loyalist.",
        "age": 29, "distance_mi": 3, "job": "Product designer", "city": "Brooklyn",
        "facts": ["5'7\"", "Never smokes", "Wants kids someday", "Dog person"],
        "prompts": [
            {"question": "My most irrational fear", "answer": "Running out of chili crisp mid-dinner"},
            {"question": "Together, we could", "answer": "Rank every dumpling spot in Flushing"},
            {"question": "I go crazy for", "answer": "A sunny Sunday at the crag"},
        ],
    },
    "jordan": {
        "bio": "Bike commuter. Bad at karaoke, great at choosing the song.",
        "age": 30, "distance_mi": 5, "job": "Nurse", "city": "Queens",
        "facts": ["5'9\"", "Sometimes drinks", "Cat person"],
        "prompts": [{"question": "A perfect first date", "answer": "Tacos, then a walk with no destination"}],
    },
    "priya": {
        "bio": "Just back from Lisbon and already planning the next trip.",
        "age": 28, "distance_mi": 2, "job": "Data analyst", "school": "NYU", "city": "Manhattan",
        "facts": ["5'4\"", "Vegetarian", "Never smokes"],
        "prompts": [
            {"question": "The way to win me over", "answer": "Know a bakery I haven't tried"},
            {"question": "I'm weirdly attracted to", "answer": "People who read the museum plaques"},
        ],
    },
    "alex": {
        "bio": "Cook, runner, occasional terrible poet.",
        "age": 32, "distance_mi": 6, "job": "Chef at a small bistro", "city": "Jersey City",
        **_FACTS,
    },
    "sam": {
        "bio": "Board game evangelist. I will teach you Catan whether you like it or not.",
        "age": 31, "distance_mi": 4, "job": "Teacher", "city": "Brooklyn",
        "facts": ["6'0\"", "Social drinker"],
        "prompts": [{"question": "Unusual skills", "answer": "I can shuffle cards like a casino dealer"}],
    },
    "riley": {
        "bio": "Weekend hiker, weekday spreadsheet person.",
        "age": 29, "distance_mi": 9, "job": "Accountant", "city": "Hoboken",
        "facts": ["5'6\"", "Dog person"],
        "prompts": [{"question": "My simple pleasures", "answer": "The first coffee and the last chapter"}],
    },
    "casey": {
        "bio": "Film photographer. Ask me about my favourite lens.",
        "age": 30, "distance_mi": 3, "job": "Photographer", "city": "Brooklyn",
        "facts": ["5'8\"", "Never smokes", "Wants kids"],
        "prompts": [
            {"question": "I'll fall for you if", "answer": "You stop for the golden hour too"},
            {"question": "Best travel story", "answer": "Missed a train in Kyoto and found the best ramen of my life"},
        ],
    },
    "taylor": {
        "bio": "Salsa on Thursdays, brunch on Sundays.",
        "age": 27, "distance_mi": 7, "job": "Marketing", "city": "Astoria",
        **_FACTS,
    },
    "jamie": {
        "bio": "Plant parent of 23. They all have names.",
        "age": 28, "distance_mi": 2, "job": "Architect", "school": "Pratt", "city": "Brooklyn",
        "facts": ["5'5\"", "Sometimes drinks"],
        "prompts": [{"question": "Green flags I look for", "answer": "You water other people's plants"}],
    },
    "morgan": {
        "bio": "Jazz bars and long walks home.",
        "age": 33, "distance_mi": 10, "job": "Lawyer", "city": "Manhattan",
        **_FACTS,
    },
}


# Swipe profiles: (key, name, app, age, distance, bio, suggestion, reason).
CANDIDATES = [
    (
        "ava",
        "Ava",
        "hinge",
        29,
        3,
        "Bookstore regular. Will judge you by your favourite sandwich.",
        "like",
        "Shares your love of reading and lives nearby.",
    ),
    (
        "noah",
        "Noah",
        "bumble",
        31,
        8,
        "Weekend skier, weekday spreadsheet wizard.",
        "like",
        "Active outdoors like you, and looking for something serious.",
    ),
    (
        "lena",
        "Lena",
        "hinge",
        27,
        12,
        "Here for a good time, not a long time.",
        "pass",
        "Wants something casual, which clashes with your dealbreakers.",
    ),
    (
        "zoe",
        "Zoe",
        "hinge",
        30,
        2,
        "Trivia captain. Dog person. Makes a mean margarita.",
        "like",
        "Strong match: dogs, trivia and close by.",
    ),
    (
        "eli",
        "Eli",
        "bumble",
        33,
        25,
        "Moved here for the mountains, stayed for the people.",
        "like",
        "Loves hiking; a bit far away.",
    ),
    (
        "nina",
        "Nina",
        "hinge",
        28,
        5,
        "Pottery class dropout, still makes mugs. Ask me about my sourdough starter.",
        "like",
        "Creative and homey; you both list baking.",
    ),
    (
        "omar",
        "Omar",
        "bumble",
        32,
        9,
        "Cyclist, podcast addict, terrible at karaoke but committed.",
        "like",
        "Active, and his prompts match your sense of humour.",
    ),
    (
        "kira",
        "Kira",
        "hinge",
        26,
        40,
        "Only in town for the winter, then off to Bali.",
        "pass",
        "Leaving soon and far away: doesn't fit what you want.",
    ),
    (
        "theo",
        "Theo",
        "bumble",
        34,
        6,
        "Architect. Will redesign your living room uninvited.",
        "like",
        "Wants something serious and lives close by.",
    ),
    (
        "ivy",
        "Ivy",
        "hinge",
        29,
        4,
        "Smoker, night owl, allergic to mornings.",
        "pass",
        "Smokes, which is one of your dealbreakers.",
    ),
    (
        "maren",
        "Maren",
        "hinge",
        30,
        3,
        "Trail runner who will absolutely stop for a pastry halfway.",
        "like",
        "Outdoorsy, close by and wants something serious.",
    ),
    (
        "dani",
        "Dani",
        "bumble",
        28,
        7,
        "ER nurse. Dark humour, soft heart, strong coffee.",
        "like",
        "Looking for a relationship, and her humour matches yours.",
    ),
    (
        "jules",
        "Jules",
        "hinge",
        31,
        11,
        "Ceramicist and part-time DJ. Sundays are for the flea market.",
        "like",
        "Creative and curious; a little further out.",
    ),
    (
        "rosa",
        "Rosa",
        "bumble",
        27,
        2,
        "New in town. Show me your favourite bodega cat.",
        "like",
        "Lives two miles away and is looking for something long-term.",
    ),
    (
        "hana",
        "Hana",
        "hinge",
        33,
        5,
        "Climbing gym regular, bad at chess, good at road trips.",
        "like",
        "Climbs like you do, and wants kids someday too.",
    ),
    (
        "beth",
        "Beth",
        "bumble",
        29,
        60,
        "Just here to see what's out there, nothing serious.",
        "pass",
        "Wants something casual, and lives an hour away.",
    ),
    (
        "mila",
        "Mila",
        "hinge",
        26,
        4,
        "Grad student in marine biology. Will talk about octopuses for hours.",
        "like",
        "Curious and close by; you both list the ocean.",
    ),
    (
        "sage",
        "Sage",
        "bumble",
        32,
        8,
        "Yoga teacher, home cook, weekend camper.",
        "like",
        "Active outdoors and looking for a partner.",
    ),
    (
        "tess",
        "Tess",
        "hinge",
        30,
        14,
        "Social smoker, full-time adventurer.",
        "pass",
        "Smokes, which is one of your dealbreakers.",
    ),
    (
        "cleo",
        "Cleo",
        "hinge",
        28,
        6,
        "Lawyer by day, salsa dancer by night. Teach me your best joke.",
        "like",
        "Wants something serious; her prompts are playful like yours.",
    ),
]

# The swipe profiles the screen is unsure about: (reason, question). The Swipe tab asks the user about these.
UNSURE = {
    "eli": ("Hikes and camps like you, but lives a long drive away.", "Is that too far for you?"),
    "tess": ("Says social smoker; you listed smoking as a dealbreaker.", "Is the odd cigarette a dealbreaker?"),
}

# What each swipe profile's dating app shows beyond the bio (`MatchProfile` in app/cards.py): Hinge shows prompts,
# Bumble mostly facts, as the apps themselves do.
CANDIDATE_PROFILES: dict[str, dict] = {
    "ava": {
        "job": "Bookseller", "city": "Park Slope",
        "facts": ["5'6\"", "Never smokes", "Wants kids someday", "Cat person"],
        "prompts": [
            {"question": "The key to my heart is", "answer": "A well-chosen paperback and a good sandwich"},
            {"question": "I'll fall for you if", "answer": "You have strong opinions on the Oxford comma"},
            {"question": "My simple pleasures", "answer": "Rainy days, a window seat, the next chapter"},
        ],
    },
    "noah": {
        "job": "Financial analyst", "school": "Cornell", "city": "Hoboken",
        "facts": ["6'1\"", "Sometimes drinks", "Relationship", "Skiing", "Hiking"],
    },
    "lena": {
        "job": "Bartender", "city": "Bushwick",
        "facts": ["5'5\"", "Drinks often", "Something casual"],
        "prompts": [{"question": "I'm looking for", "answer": "Someone fun for the summer, no strings"}],
    },
    "zoe": {
        "job": "Veterinary technician", "city": "Williamsburg",
        "facts": ["5'7\"", "Never smokes", "Wants kids", "Dog person"],
        "prompts": [
            {"question": "We'll get along if", "answer": "You can name a 90s one-hit wonder on the spot"},
            {"question": "My most irrational fear", "answer": "Losing trivia on a geography question"},
            {"question": "A perfect first date", "answer": "Margaritas, then the dog park with Biscuit"},
        ],
    },
    "eli": {
        "job": "Park ranger", "city": "Beacon",
        "facts": ["5'11\"", "Never smokes", "Relationship", "Hiking", "Camping"],
    },
    "nina": {
        "job": "Pastry chef", "city": "Astoria",
        "facts": ["5'3\"", "Never smokes", "Open to kids"],
        "prompts": [
            {"question": "I geek out on", "answer": "Sourdough hydration ratios. Sorry in advance"},
            {"question": "Together, we could", "answer": "Throw a dinner party with too much bread"},
        ],
    },
    "omar": {
        "job": "Podcast producer", "city": "Crown Heights",
        "facts": ["5'10\"", "Sometimes drinks", "Relationship", "Cycling", "Karaoke"],
    },
    "kira": {
        "job": "Freelance photographer", "city": "Lower East Side",
        "facts": ["5'8\"", "Something casual", "Travel"],
        "prompts": [{"question": "This year, I really want to", "answer": "Surf every day in Canggu"}],
    },
    "theo": {
        "job": "Architect", "school": "Pratt", "city": "Fort Greene",
        "facts": ["6'0\"", "Never smokes", "Relationship", "Wants kids", "Design"],
    },
    "ivy": {
        "job": "Sound engineer", "city": "Greenpoint",
        "facts": ["5'6\"", "Smokes", "Drinks often"],
        "prompts": [{"question": "My ideal Sunday", "answer": "Waking up at 2 pm, no apologies"}],
    },
    "maren": {
        "job": "Physical therapist", "city": "Prospect Heights",
        "facts": ["5'8\"", "Never smokes", "Wants kids someday", "Dog person"],
        "prompts": [
            {"question": "I'm convinced that", "answer": "Every long run deserves a croissant"},
            {"question": "Green flags I look out for", "answer": "You say yes to a 6 am hike"},
            {"question": "Two truths and a lie", "answer": "I've run a marathon, I hate cinnamon, I own 11 plants"},
        ],
    },
    "dani": {
        "job": "ER nurse", "school": "Hunter College", "city": "Harlem",
        "facts": ["5'4\"", "Sometimes drinks", "Relationship", "Coffee", "True crime"],
    },
    "jules": {
        "job": "Ceramicist", "city": "Ridgewood",
        "facts": ["5'9\"", "Never smokes", "Open to kids"],
        "prompts": [
            {"question": "Let's debate this topic", "answer": "Vinyl sounds better and I can prove it"},
            {"question": "I'll pick the bar if", "answer": "You pick the flea market stall"},
        ],
    },
    "rosa": {
        "job": "UX researcher", "city": "Carroll Gardens",
        "facts": ["5'3\"", "Never smokes", "Relationship", "Cats", "Brunch"],
    },
    "hana": {
        "job": "Software engineer", "school": "Columbia", "city": "Gowanus",
        "facts": ["5'5\"", "Never smokes", "Wants kids", "Climbing"],
        "prompts": [
            {"question": "My greatest strength", "answer": "Packing a car for a road trip like it's Tetris"},
            {"question": "You should leave a comment if", "answer": "You know a crag within two hours of the city"},
            {"question": "I want someone who", "answer": "Will belay me and also let me win at chess, sometimes"},
        ],
    },
    "beth": {
        "job": "Real estate agent", "city": "Stamford",
        "facts": ["5'7\"", "Drinks often", "Something casual"],
    },
    "mila": {
        "job": "Marine biology PhD student", "school": "NYU", "city": "East Village",
        "facts": ["5'2\"", "Never smokes", "Open to kids", "Vegetarian"],
        "prompts": [
            {"question": "I geek out on", "answer": "Octopuses. They have three hearts and no patience"},
            {"question": "Weirdest gift I have given or received", "answer": "A jar of sand from every beach I've visited"},
        ],
    },
    "sage": {
        "job": "Yoga teacher", "city": "Ditmas Park",
        "facts": ["5'6\"", "Never smokes", "Relationship", "Camping", "Cooking"],
    },
    "tess": {
        "job": "Travel writer", "city": "Chelsea",
        "facts": ["5'7\"", "Smokes socially", "Something casual"],
        "prompts": [{"question": "My most spontaneous moment", "answer": "Booked a one-way to Lisbon on a Tuesday"}],
    },
    "cleo": {
        "job": "Associate at a law firm", "school": "Fordham Law", "city": "Upper West Side",
        "facts": ["5'5\"", "Sometimes drinks", "Wants kids someday", "Dancing"],
        "prompts": [
            {"question": "Do you agree or disagree that", "answer": "Salsa is a better first date than drinks"},
            {"question": "The quickest way to my heart", "answer": "A joke so bad it's good"},
            {"question": "I'm known for", "answer": "Closing arguments at the dinner table"},
        ],
    },
}


def _remove_swipes(db: Connection, user_id: int) -> None:
    where = {"user_id": user_id, "prefix": PREFIX + "%"}
    db.execute(
        text(
            "DELETE FROM paid_item_proposals WHERE user_id = :user_id AND candidate_id IN"
            " (SELECT id FROM swipe_candidates WHERE user_id = :user_id AND profile_id LIKE :prefix)"
        ),
        where,
    )
    db.execute(text("DELETE FROM swipe_candidates WHERE user_id = :user_id AND profile_id LIKE :prefix"), where)


def seed_swipes(db: Connection, user_id: int) -> dict[str, int]:
    """Replace the demo swipe profiles with fresh, undecided ones and a Rose to approve. Returns their IDs by key.

    Swiping uses them up, so `--swipes` runs this alone to fill the Swipe tab again without touching the cards.
    """
    _remove_swipes(db, user_id)
    candidate_ids: dict[str, int] = {}
    for key, name, app, age, distance, bio, suggestion, reason in CANDIDATES:
        candidate_ids[key] = db.execute(
            text(
                """
                INSERT INTO swipe_candidates (user_id, app, profile_id, name, bio, photos, age, distance_mi,
                                              profile, suggestion, reason, question, source)
                VALUES (:user_id, :app, :profile_id, :name, :bio, CAST(:photos AS jsonb), :age, :distance,
                        CAST(:profile AS jsonb), :suggestion, :reason, :question, 'model')
                RETURNING id
                """
            ),
            {
                "user_id": user_id,
                "app": app,
                "profile_id": PREFIX + key,
                "name": name,
                "bio": bio,
                "photos": json.dumps(_media(key, wide=False)),
                "age": age,
                "distance": distance,
                "profile": json.dumps({"bio": bio, "age": age, "distance_mi": distance, **CANDIDATE_PROFILES[key]}),
                "suggestion": "unsure" if key in UNSURE else suggestion,
                "reason": UNSURE[key][0] if key in UNSURE else reason,
                "question": UNSURE[key][1] if key in UNSURE else None,
            },
        ).scalar_one()
    db.execute(
        text(
            "INSERT INTO paid_item_proposals (user_id, app, item, candidate_id, reason, cost)"
            " VALUES (:user_id, 'hinge', 'rose', :candidate_id, :reason, '$3.99')"
        ),
        {
            "user_id": user_id,
            "candidate_id": candidate_ids["zoe"],
            "reason": "Zoe is your strongest match this week; a Rose puts you at the top of her list.",
        },
    )
    return candidate_ids


def _remove(db: Connection, user_id: int) -> None:
    where = {"user_id": user_id, "prefix": PREFIX + "%"}
    db.execute(text("DELETE FROM cards WHERE user_id = :user_id AND external_id LIKE :prefix"), where)
    _remove_swipes(db, user_id)
    db.execute(text("DELETE FROM llm_calls WHERE user_id = :user_id AND model LIKE :prefix"), where)


def seed(db: Connection, user_id: int, now: datetime | None = None) -> None:
    """Replace the account's demo data with a fresh set, timed relative to `now`."""
    now = now or datetime.now(UTC)
    _remove(db, user_id)
    card_ids: dict[str, int] = {}
    for key, name, app, stage, age_days, fields, messages in CARDS:
        created = now - timedelta(days=age_days)
        card_ids[key] = card_id = db.execute(
            text(
                """
                INSERT INTO cards (user_id, app, external_id, name, stage, stage_changed_at, created_at, topic,
                                   next_action, due_date, stalled_at, date_rating, date_note, date_rated_at)
                VALUES (:user_id, :app, :external_id, :name, :stage, :changed, :created, :topic, :next_action,
                        :due_date, :stalled_at, :date_rating, :date_note, :date_rated_at)
                RETURNING id
                """
            ),
            {
                "user_id": user_id,
                "app": app,
                "external_id": PREFIX + key,
                "name": name,
                "stage": stage,
                "changed": created + timedelta(days=age_days / 2),
                "created": created,
                "topic": fields.get("topic", ""),
                "next_action": fields.get("next_action"),
                "due_date": (now + timedelta(days=fields["due_date"])).date() if "due_date" in fields else None,
                "stalled_at": now - timedelta(days=fields["stalled"]) if "stalled" in fields else None,
                "date_rating": fields.get("date_rating"),
                "date_note": fields.get("date_note"),
                "date_rated_at": now - timedelta(days=3) if "date_rating" in fields else None,
            },
        ).scalar_one()
        store_profile(db, user_id, card_id, PROFILES.get(key, {}), _media(key, wide=True))
        for n, (sender, body, hours_ago) in enumerate(messages):
            db.execute(
                text(
                    "INSERT INTO messages (user_id, card_id, external_id, sender, body, sent_at, handover)"
                    " VALUES (:user_id, :card_id, :external_id, :sender, :body, :sent_at, :handover)"
                ),
                {
                    "user_id": user_id,
                    "card_id": card_id,
                    "external_id": f"{PREFIX}{key}-{n}",
                    "sender": sender,
                    "body": body,
                    "sent_at": now - timedelta(hours=hours_ago),
                    "handover": ["asks_if_ai"] if key == "priya" and n == len(messages) - 1 else None,
                },
            )

    # Priya asked whether she is talking to an AI: the card waits for the user (a handover).
    db.execute(
        text(
            "UPDATE cards SET handover = 'pending', handover_suggestions = :suggestions"
            " WHERE id = :id AND user_id = :user_id"
        ),
        {
            "id": card_ids["priya"],
            "user_id": user_id,
            "suggestions": [
                "Ha, I do use an assistant to help me keep up with chats, but the Lisbon trip idea is all me",
                "Fair question! Some help with wording, but I'm very real. Want to prove it over coffee?",
            ],
        },
    )

    for key, kind, status, body, fields in DRAFTS:
        db.execute(
            text(
                """
                INSERT INTO drafts (user_id, card_id, kind, status, original, guardrail, hot_lead, send_at,
                                    timing_reason, copied_at, created_at, updated_at)
                VALUES (:user_id, :card_id, :kind, :status, :original, :guardrail, :hot_lead, :send_at,
                        :timing_reason, :copied_at, :created, :created)
                """
            ),
            {
                "user_id": user_id,
                "card_id": card_ids[key],
                "kind": kind,
                "status": status,
                "original": body,
                "guardrail": fields.get("guardrail", []),
                "hot_lead": fields.get("hot_lead", False),
                "send_at": now + timedelta(hours=fields["send_at_hours"]) if "send_at_hours" in fields else None,
                "timing_reason": fields.get("timing_reason", ""),
                "copied_at": now - timedelta(hours=fields["copied_hours"]) if "copied_hours" in fields else None,
                "created": now - timedelta(minutes=30),
            },
        )

    for key, reads in READS.items():
        db.execute(
            text(
                "INSERT INTO inferences (user_id, card_id, kind, value, evidence, confidence)"
                " VALUES (:user_id, :card_id, :kind, :value, :evidence, :confidence)"
            ),
            [
                {
                    "user_id": user_id,
                    "card_id": card_ids[key],
                    "kind": kind,
                    "value": value,
                    "evidence": evidence,
                    "confidence": confidence,
                }
                for kind, value, evidence, confidence in reads
            ],
        )

    candidate_ids = seed_swipes(db, user_id)

    # What the activity log and the dashboard show: past actions, AI spend and time in the app.
    actions = [
        ("message", "hinge", f"card:{card_ids['maya']}", "you approved a draft", 25),
        ("message", "hinge", f"card:{card_ids['sam']}", "you approved a draft", 69),
        ("like", "bumble", f"candidate:{candidate_ids['noah']}", "you swiped", 5),
        ("message", "bumble", f"card:{card_ids['riley']}", "you approved a draft", 95),
    ]
    db.execute(
        text(
            "INSERT INTO audit_log (user_id, type, app, target, trigger, created_at)"
            " VALUES (:user_id, :type, :app, :target, :trigger, :created_at)"
        ),
        [
            {
                "user_id": user_id,
                "type": type_,
                "app": app,
                "target": target,
                "trigger": trigger,
                "created_at": now - timedelta(hours=hours),
            }
            for type_, app, target, trigger, hours in actions
        ],
    )
    db.execute(
        text(
            "INSERT INTO llm_calls (user_id, purpose, model, input_tokens, output_tokens, cost_usd, created_at)"
            " VALUES (:user_id, :purpose, :model, 2400, 300, :cost, :created_at)"
        ),
        [
            {
                "user_id": user_id,
                "purpose": purpose,
                "model": PREFIX + "model",
                "cost": cost,
                "created_at": now - timedelta(days=days),
            }
            for purpose, cost, days in [("draft", 0.42, 1), ("read", 0.18, 2), ("draft", 0.37, 4), ("swipe", 0.25, 6)]
        ],
    )
    db.execute(
        text("INSERT INTO app_time (user_id, seconds, recorded_at) VALUES (:user_id, :seconds, :recorded_at)"),
        [
            {"user_id": user_id, "seconds": seconds, "recorded_at": now - timedelta(days=days)}
            for seconds, days in [(540, 1), (720, 3), (900, 8), (1500, 15), (1800, 22)]
        ],
    )

    # The account's own setup, filled in only where it is still empty, so a real setting is never overwritten.
    where = {"user_id": user_id}
    db.execute(
        text(
            "INSERT INTO autonomy_settings (user_id, job, level)"
            " SELECT :user_id, j.name, 'copilot' FROM unnest(ARRAY['chat', 'profile', 'swipe']) AS j(name)"
            " WHERE NOT EXISTS (SELECT 1 FROM autonomy_settings a WHERE a.user_id = :user_id AND a.job = j.name)"
        ),
        where,
    )
    db.execute(
        text("UPDATE users SET swipe_layout = 'one_at_a_time' WHERE id = :user_id AND swipe_layout IS NULL"), where
    )
    db.execute(
        text(
            "INSERT INTO preferences (user_id, version, wishes, must_haves, dealbreakers)"
            " SELECT :user_id, 1, :wishes, CAST(:must_haves AS jsonb), CAST(:dealbreakers AS jsonb)"
            " WHERE NOT EXISTS (SELECT 1 FROM preferences WHERE user_id = :user_id)"
        ),
        {
            "user_id": user_id,
            "wishes": "Someone active and curious who wants something serious",
            "must_haves": json.dumps(["Within 20 km", "Likes the outdoors"]),
            "dealbreakers": json.dumps(["Only looking for something casual", "Smokes"]),
        },
    )
    db.execute(
        text(
            "INSERT INTO voice_profiles (user_id, answers, profile) VALUES (:user_id, CAST(:answers AS jsonb), :profile)"
            " ON CONFLICT (user_id) DO NOTHING"
        ),
        {
            "user_id": user_id,
            "answers": json.dumps(
                {
                    "How do you usually open a chat with a new match?": "A playful question about their photos",
                    "Describe how you text in a few words: funny, warm, dry, flirty?": "Funny and warm",
                    "Do you send short messages or longer ones?": "Short",
                    "Do you use emoji, capital letters and full punctuation?": "Capitals, few emoji",
                    "How do you ask someone out?": "Suggest a specific place and day",
                    "What would you never say in a chat?": "Anything negative about exes",
                }
            ),
            "profile": "Short, warm and playful. Opens with a teasing question about something in the profile, "
            "keeps messages to one or two lines, and asks someone out with a concrete place and day.",
        },
    )
    db.execute(
        text(
            "INSERT INTO bios (user_id, app, bio, prompts) VALUES (:user_id, 'hinge', :bio, CAST(:prompts AS jsonb))"
            " ON CONFLICT (user_id, app) DO NOTHING"
        ),
        {
            "user_id": user_id,
            "bio": "Climber, bad cook, good listener.",
            "prompts": json.dumps(
                {
                    "A shower thought I recently had": "Dogs probably think we're terrible at fetching",
                    "My simple pleasures": "Sunday bouldering and a long breakfast after",
                }
            ),
        },
    )


if __name__ == "__main__":
    user = int(sys.argv[1])
    with create_engine(database_url()).begin() as connection:
        if "--swipes" in sys.argv:
            seed_swipes(connection, user)
            print(f"Seeded {len(CANDIDATES)} fresh swipe profiles for user {user}.")
        elif "--remove" in sys.argv:
            _remove(connection, user)
            print(f"Removed the demo data of user {user}.")
        else:
            seed(connection, user)
            print(f"Seeded demo data for user {user}: {len(CARDS)} matches, {len(CANDIDATES)} swipe profiles.")
