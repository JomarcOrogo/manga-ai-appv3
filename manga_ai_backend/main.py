from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel
import requests
import json
import re
import os
from dotenv import load_dotenv
from supabase import create_client, Client

load_dotenv()

SUPABASE_URL = os.getenv("SUPABASE_URL")
SUPABASE_SERVICE_ROLE_KEY = os.getenv("SUPABASE_SERVICE_ROLE_KEY")

supabase: Client | None = None

if SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY:
    supabase = create_client(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY)

app = FastAPI()

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
)

OLLAMA_URL = "http://localhost:11434/api/chat"
MODEL_NAME = "qwen2.5:3b"
JIKAN_MANGA_URL = "https://api.jikan.moe/v4/manga"
MALTRENDS_MANGA_URL = "https://raw.githubusercontent.com/mrpudn/maltrends/main/data/manga.jsonl"
MALTRENDS_MANGA_RANKING_URL = "https://raw.githubusercontent.com/mrpudn/maltrends/main/data/manga-ranking.jsonl"


class RecommendRequest(BaseModel):
    genre: str
    mood: str
    theme: str = ""
    content_type: str = "manga"  # manga, manhwa, manhua, any


class ChatRequest(BaseModel):
    prompt: str
    user_id: str | None = None


def build_search_query(genre: str, mood: str, theme: str) -> str:
    parts = []

    if genre.strip():
        parts.append(genre.strip())

    if theme.strip():
        parts.append(theme.strip())

    if not parts and mood.strip():
        parts.append(mood.strip())

    if not parts:
        parts.append("popular")

    return " ".join(parts)

def fetch_jikan_full_details(mal_id: int):
    try:
        url = f"https://api.jikan.moe/v4/manga/{mal_id}/full"
        response = requests.get(url, timeout=30)

        if response.status_code != 200:
            return {}

        return response.json().get("data", {})

    except Exception:
        return {}


def fetch_jikan_candidates(
    genre: str,
    mood: str,
    theme: str,
    content_type: str,
    limit: int = 10,
    search_override: str = ""
):
    query = search_override.strip() if search_override.strip() else build_search_query(genre, mood, theme)

    params = {
        "q": query,
        "limit": limit,
        "sfw": "true",
        "order_by": "score",
        "sort": "desc",
    }

    try:
        response = requests.get(JIKAN_MANGA_URL, params=params, timeout=30)

        if response.status_code != 200:
            raise HTTPException(
                status_code=500,
                detail=f"Jikan error {response.status_code}: {response.text}"
            )

        raw_items = response.json().get("data", [])

    except requests.exceptions.RequestException as e:
        raise HTTPException(status_code=500, detail=f"Jikan connection error: {str(e)}")

    normalized_type = content_type.strip().lower()
    candidates = []

    for item in raw_items:
        item_type = (item.get("type") or "").strip().lower()

        if normalized_type != "any" and item_type != normalized_type:
            continue

        genres_list = [g.get("name", "") for g in item.get("genres", [])]
        themes_list = [t.get("name", "") for t in item.get("themes", [])]
        demographics_list = [d.get("name", "") for d in item.get("demographics", [])]
        full_details = fetch_jikan_full_details(item.get("mal_id"))

        candidates.append({
            "mal_id": item.get("mal_id"),
            "title": item.get("title"),
            "type": item.get("type"),
            "score": item.get("score") or full_details.get("score"),
            "rank": item.get("rank") or full_details.get("rank"),
            "popularity": item.get("popularity") or full_details.get("popularity"),
            "members": item.get("members") or full_details.get("members"),
            "status": item.get("status"),
            "chapters": item.get("chapters"),
            "synopsis": item.get("synopsis") or "",
            "genres": genres_list,
            "themes": themes_list,
            "demographics": demographics_list,
            "image_url": ((item.get("images") or {}).get("jpg") or {}).get("image_url"),
            "jikan_url": item.get("url"),
        })

    if not candidates:
        for item in raw_items[:5]:
            genres_list = [g.get("name", "") for g in item.get("genres", [])]
            themes_list = [t.get("name", "") for t in item.get("themes", [])]
            demographics_list = [d.get("name", "") for d in item.get("demographics", [])]

            candidates.append({
                "mal_id": item.get("mal_id"),
                "title": item.get("title"),
                "type": item.get("type"),
                "score": item.get("score") or full_details.get("score"),
                "rank": item.get("rank") or full_details.get("rank"),
                "popularity": item.get("popularity") or full_details.get("popularity"),
                "members": item.get("members") or full_details.get("members"),
                "status": item.get("status"),
                "chapters": item.get("chapters"),
                "synopsis": item.get("synopsis") or "",
                "genres": genres_list,
                "themes": themes_list,
                "demographics": demographics_list,
                "image_url": ((item.get("images") or {}).get("jpg") or {}).get("image_url"),
                "jikan_url": item.get("url"),
            })

    return candidates[:5]

def extract_manual_constraints(user_prompt: str):
    text = user_prompt.lower()

    min_chapters = None
    min_score = None
    content_type = None

    # Extract 100+ chapters, 100 chapters, at least 100 chapters, over 100 chapters
    chapter_match = re.search(r'(\d+)\s*\+?\s*chapters?', text)
    if chapter_match:
        min_chapters = int(chapter_match.group(1))

    # Extract at least 7/10, 7 stars, 7 score, rating 7
    score_match = re.search(r'(\d+(?:\.\d+)?)\s*/\s*10', text)
    if score_match:
        min_score = float(score_match.group(1))
    else:
        score_match = re.search(r'(?:at least|atleast|min(?:imum)?|over|above)\s*(\d+(?:\.\d+)?)\s*(?:stars?|score|rating)?', text)
        if score_match:
            min_score = float(score_match.group(1))

    # Detect type from plural words too
    has_manga = "manga" in text
    has_manhwa = "manhwa" in text or "manhwas" in text
    has_manhua = "manhua" in text or "manhuas" in text

    if has_manhwa and not has_manga and not has_manhua:
        content_type = "manhwa"
    elif has_manhua and not has_manga and not has_manhwa:
        content_type = "manhua"
    elif has_manga and not has_manhwa and not has_manhua:
        content_type = "manga"
    elif has_manga or has_manhwa or has_manhua:
        content_type = "any"

    return {
        "min_chapters": min_chapters,
        "min_score": min_score,
        "content_type": content_type
    }

def extract_prompt_details(user_prompt: str):
    payload = {
        "model": MODEL_NAME,
        "messages": [
            {
                "role": "system",
                "content": (
                    "Extract manga recommendation intent from the user message. "
                    "Return VALID JSON only using this exact format: "
                    '{"search_query":"","genre":"","mood":"","theme":"","content_type":"any","min_chapters":null,"min_score":null} '
                    "Rules: "
                    "1. content_type must be only one of: manga, manhwa, manhua, any. "
                    "2. If the user says manga or manhua together, use any. "
                    "3. If a specific title is mentioned, put a short search-friendly phrase in search_query. "
                    "4. Keep fields short. "
                    "5. Do not add explanation outside JSON."
                    "6. If the user asks for at least, minimum, more than, or over a number of chapters, extract it as min_chapters. "
                    "7. If the user asks for minimum stars, rating, score, or at least a number like 8/10, extract it as min_score. "
                )
            },
            {
                "role": "user",
                "content": user_prompt
            }
        ],
        "stream": False
    }

    fallback = {
        "search_query": "",
        "genre": "",
        "mood": "",
        "theme": user_prompt,
        "content_type": "any"
    }

    try:
        response = requests.post(OLLAMA_URL, json=payload, timeout=60)

        if response.status_code != 200:
            return fallback

        data = response.json()
        content = data["message"]["content"].strip()

        match = re.search(r"\{.*\}", content, re.DOTALL)
        if not match:
            return fallback

        parsed = json.loads(match.group(0))

        return {
            "search_query": parsed.get("search_query", ""),
            "genre": parsed.get("genre", ""),
            "mood": parsed.get("mood", ""),
            "theme": parsed.get("theme", ""),
            "content_type": parsed.get("content_type", "any") or "any"
        }

    except Exception:
        return fallback


def load_maltrends_jsonl(url: str, max_lines: int = 30000):
    items = []

    try:
        response = requests.get(url, timeout=60)

        if response.status_code != 200:
            return []

        for index, line in enumerate(response.text.splitlines()):
            if index >= max_lines:
                break

            line = line.strip()
            if not line:
                continue

            try:
                items.append(json.loads(line))
            except json.JSONDecodeError:
                continue

        return items

    except Exception:
        return []


def find_maltrends_history(mal_id: int):
    """
    Best-effort MALTrends lookup.
    Because MALTrends is a JSONL dataset and may change shape,
    this function searches flexibly by MAL ID and extracts useful fields.
    """

    manga_rows = load_maltrends_jsonl(MALTRENDS_MANGA_URL)
    ranking_rows = load_maltrends_jsonl(MALTRENDS_MANGA_RANKING_URL)

    target_id = str(mal_id)

    matched_rows = []

    for row in manga_rows + ranking_rows:
        row_text = json.dumps(row)

        if target_id in row_text:
            matched_rows.append(row)

    if not matched_rows:
        return {
            "available": False,
            "message": "No MALTrends history found for this title yet.",
            "today": {},
            "last_week": {},
            "last_month": {},
            "changes": {}
        }

    # Try to extract possible values from the latest matching rows.
    # This is intentionally flexible because MALTrends JSONL fields can vary.
    latest = matched_rows[-1]
    previous_week = matched_rows[-2] if len(matched_rows) >= 2 else {}
    previous_month = matched_rows[-5] if len(matched_rows) >= 5 else {}

    def get_possible(row, keys):
        for key in keys:
            if key in row:
                return row.get(key)
        return None

    today_rank = get_possible(latest, ["rank", "ranking", "manga_rank"])
    today_popularity = get_possible(latest, ["popularity", "popularity_rank"])
    today_members = get_possible(latest, ["members", "num_list_users", "member_count"])

    week_rank = get_possible(previous_week, ["rank", "ranking", "manga_rank"])
    week_popularity = get_possible(previous_week, ["popularity", "popularity_rank"])
    week_members = get_possible(previous_week, ["members", "num_list_users", "member_count"])

    month_rank = get_possible(previous_month, ["rank", "ranking", "manga_rank"])
    month_popularity = get_possible(previous_month, ["popularity", "popularity_rank"])
    month_members = get_possible(previous_month, ["members", "num_list_users", "member_count"])

    def change(current, old):
        if current is None or old is None:
            return None

        try:
            return old - current
        except Exception:
            return None

    return {
        "available": True,
        "today": {
            "rank": today_rank,
            "popularity": today_popularity,
            "members": today_members
        },
        "last_week": {
            "rank": week_rank,
            "popularity": week_popularity,
            "members": week_members
        },
        "last_month": {
            "rank": month_rank,
            "popularity": month_popularity,
            "members": month_members
        },
        "changes": {
            "rank_change_from_last_week": change(today_rank, week_rank),
            "rank_change_from_last_month": change(today_rank, month_rank),
            "popularity_change_from_last_week": change(today_popularity, week_popularity),
            "popularity_change_from_last_month": change(today_popularity, month_popularity),
        }
    }


def rank_with_ollama(
    candidates,
    genre: str,
    mood: str,
    theme: str,
    content_type: str,
    user_prompt: str = ""
):
    candidate_map = {str(item["mal_id"]): item for item in candidates}

    prompt = f"""
You are a manga recommendation assistant.

IMPORTANT RULES:
- Use ONLY the candidates given below.
- Do NOT invent titles.
- Choose up to 5 recommendations if available.
- Return VALID JSON ONLY.
- Use this exact format:
{{
  "recommendations": [
    {{
      "mal_id": 123,
      "why_it_matches": "short explanation"
    }}
  ]
}}

User raw request:
{user_prompt}

User preferences:
- genre: {genre}
- mood: {mood}
- theme: {theme}
- content_type: {content_type}

Important explanation rules:
- Only use information that appears in the candidate fields.
- Do not claim a theme exists unless it is shown in genres, themes, or synopsis.
- Keep each explanation short and clear.

Candidate titles:
{json.dumps(candidates, ensure_ascii=False)}
""".strip()

    payload = {
        "model": MODEL_NAME,
        "messages": [
            {
                "role": "system",
                "content": "You rank real manga candidates and explain the best matches. Output JSON only."
            },
            {
                "role": "user",
                "content": prompt
            }
        ],
        "stream": False
    }

    try:
        response = requests.post(OLLAMA_URL, json=payload, timeout=120)

        if response.status_code != 200:
            raise Exception(f"Ollama error {response.status_code}: {response.text}")

        data = response.json()
        content = data["message"]["content"].strip()

        match = re.search(r"\{.*\}", content, re.DOTALL)
        if not match:
            raise Exception("No JSON object found in Ollama response.")

        parsed = json.loads(match.group(0))
        ranked = parsed.get("recommendations", [])

        results = []
        for item in ranked[:5]:
            mal_id = str(item.get("mal_id"))
            if mal_id not in candidate_map:
                continue

            original = candidate_map[mal_id]
            results.append({
                "mal_id": original["mal_id"],
                "title": original["title"],
                "type": original["type"],
                "score": original["score"],
                "rank": original.get("rank"),
                "popularity": original.get("popularity"),
                "members": original.get("members"),
                "status": original["status"],
                "chapters": original["chapters"],
                "genres": original["genres"],
                "themes": original["themes"],
                "demographics": original["demographics"],
                "image_url": original["image_url"],
                "jikan_url": original["jikan_url"],
                "trend_history": find_maltrends_history(original["mal_id"]),
                "why_it_matches": item.get(
                    "why_it_matches",
                    "Good match for your preferences."
                )
            })

        if results:
            return results

    except Exception:
        pass

    fallback = []
    for item in candidates[:5]:
        fallback.append({
            "mal_id": item["mal_id"],
            "title": item["title"],
            "type": item["type"],
            "score": item["score"],
            "rank": item.get("rank"),
            "popularity": item.get("popularity"),
            "members": item.get("members"),
            "status": item["status"],
            "chapters": item["chapters"],
            "genres": item["genres"],
            "themes": item["themes"],
            "demographics": item["demographics"],
            "image_url": item["image_url"],
            "jikan_url": item["jikan_url"],
            "trend_history": find_maltrends_history(original["mal_id"]),
            "why_it_matches": "This was selected from real Jikan results and appears relevant to your request."
        })

    return fallback


@app.get("/")
def root():
    return {"message": "Manga AI backend is running with Jikan + Ollama + Chat"}


@app.get("/test-jikan")
def test_jikan():
    candidates = fetch_jikan_candidates(
        genre="fantasy",
        mood="exciting",
        theme="isekai",
        content_type="manga"
    )
    return {
        "success": True,
        "count": len(candidates),
        "results": candidates[:3]
    }


@app.post("/recommend")
def recommend(data: RecommendRequest):
    candidates = fetch_jikan_candidates(
        genre=data.genre,
        mood=data.mood,
        theme=data.theme,
        content_type=data.content_type
    )

    if not candidates:
        return {
            "success": False,
            "message": "No Jikan results found.",
            "preferences": data.model_dump(),
            "results": []
        }

    ranked_results = rank_with_ollama(
        candidates=candidates,
        genre=data.genre,
        mood=data.mood,
        theme=data.theme,
        content_type=data.content_type
    )

    return {
        "success": True,
        "source": "jikan+ollama",
        "preferences": data.model_dump(),
        "candidate_count": len(candidates),
        "results": ranked_results
    }

def save_search_history(prompt: str, interpreted_preferences: dict, user_id: str | None = None):
    if not supabase:
        print("Supabase is not configured. Search history was not saved.")
        return

    try:
        supabase.table("search_history").insert({
            "user_id": user_id,
            "prompt": prompt,
            "interpreted_preferences": interpreted_preferences
        }).execute()

        print("Search history saved successfully.")

    except Exception as e:
        print(f"Supabase search history save error: {e}")


@app.post("/chat")
def chat(data: ChatRequest):
    interpreted = extract_prompt_details(data.prompt)


    save_search_history(data.prompt, interpreted, data.user_id)

    candidates = fetch_jikan_candidates(
        genre=interpreted["genre"],
        mood=interpreted["mood"],
        theme=interpreted["theme"],
        content_type=interpreted["content_type"],
        search_override=interpreted["search_query"]
    )

    if not candidates:
        return {
            "success": False,
            "message": "No recommendations found.",
            "user_prompt": data.prompt,
            "interpreted_preferences": interpreted,
            "results": []
        }

    

    ranked_results = rank_with_ollama(
        candidates=candidates,
        genre=interpreted["genre"],
        mood=interpreted["mood"],
        theme=interpreted["theme"],
        content_type=interpreted["content_type"],
        user_prompt=data.prompt
    )

    return {
        "success": True,
        "source": "chat+jikan+ollama",
        "user_prompt": data.prompt,
        "interpreted_preferences": interpreted,
        "assistant_message": "Here are some real manga recommendations based on your message.",
        "results": ranked_results
    }

@app.get("/history")
def get_search_history(user_id: str | None = None):
    if not supabase:
        return {
            "success": False,
            "message": "Supabase is not configured.",
            "history": []
        }

    try:
        query = (
            supabase.table("search_history")
            .select("*")
            .order("created_at", desc=True)
            .limit(20)
        )

        if user_id:
            query = query.eq("user_id", user_id)

        response = query.execute()

        return {
            "success": True,
            "history": response.data
        }

    except Exception as e:
        return {
            "success": False,
            "message": f"Failed to load history: {str(e)}",
            "history": []
        }