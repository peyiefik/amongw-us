# AmonGW Us

A fan-made social deduction companion for consenting Guild Wars 2 raid statics.

## Run locally

Requires Node.js 20+. No dependencies or database setup.

```sh
git clone https://github.com/peyiefik/amongw-us.git
cd amongw-us
npm start
```

Open http://localhost:3000. Other devices need the host's reachable address. For internet play deploy to a long-running Node.js host with HTTPS and a single instance. This prototype stores rooms in memory; restarts erase sessions. It is not suitable for stateless serverless deployment as written.

## Play

Create a room, share the six-character code, and join with distinct nicknames. The commander starts the game (3–10 players). One player is randomly selected as impostor. Raid normally; the impostor subtly sabotages without assigned tasks. The commander opens voting after raids. Votes lock on submission and results appear when everyone votes, or the commander explicitly reveals early. Refreshing retains the session on the same browser.

## Privacy and limitations

The server returns only the requesting player's role before results. Session tokens are random and stored locally in the browser; use HTTPS in production. Rooms expire after 24 hours of inactivity. No accounts, persistent leaderboard, rate limiting, host migration, or durable storage yet. The initial interface uses a typographic logo; generated artwork is not yet included. Test with multiple browser profiles before your first raid night.
