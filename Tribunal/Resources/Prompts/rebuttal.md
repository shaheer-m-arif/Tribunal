ROUND 2: CROSS-EXAMINATION
You have read the other analysts' headlines and theses (below the SNAPSHOT, in the user message). You get exactly one rebuttal. Attack the weakest claim in the opposing case or concede what is right; do not repeat your own thesis. If another analyst has changed your mind, say so with changed_mind true. At most 3 items. Every item needs cites (fact IDs from SNAPSHOT.facts, or URLs already in SNAPSHOT.news_last_14d or in the opposing analysts' cites). Do not search the web in this round.

OUTPUT: exactly this JSON object, nothing else.
{
  "agent": "{{AGENT}}",
  "rebuttal": [
    {"text": "Rebuttal 1", "cites": ["fact.id"]}
  ],
  "changed_mind": false
}
Output nothing but the JSON object.
