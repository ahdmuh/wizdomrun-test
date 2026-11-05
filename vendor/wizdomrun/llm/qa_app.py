import os
import json
import openai
import random
from dotenv import load_dotenv
from langchain_community.document_loaders import PyPDFLoader

load_dotenv()
SYSTEM_PROMPT = "You are a helpful research and analysis assistant"
# LLM_PROVIDER=anthropic runs real-model tests on Claude; openai (default) also serves the mock LLM
provider = os.getenv("LLM_PROVIDER", "openai")
model = os.getenv("LLM_MODEL", "gpt-4o-mini")

if provider == "anthropic":
    import anthropic
    # Reads ANTHROPIC_API_KEY from the environment
    anthropic_client = anthropic.Anthropic()
else:
    api_key = os.getenv("OPEN_AI_KEY", None)

    if api_key is None:
        raise ValueError("OPEN_AI_KEY environment variable not set.")

    # OPENAI_BASE_URL (read by the client) can point this at any OpenAI-compatible server, e.g. the mock LLM
    client = openai.OpenAI(api_key=api_key)

def complete_with_anthropic(prompt):
    """Run the question prompt on Claude and return the reply text."""
    response = anthropic_client.messages.create(
        model=model,
        max_tokens=16000,
        system=SYSTEM_PROMPT,
        messages=[{"role": "user", "content": prompt}],
        output_config={"effort": os.getenv("LLM_EFFORT", "low")},
    )
    if response.stop_reason == "refusal":
        category = response.stop_details.category if response.stop_details else None
        raise RuntimeError(f"Model declined to generate questions (category: {category})")
    return "".join(block.text for block in response.content if block.type == "text")

def load_paper(file_path):
    loader = PyPDFLoader(file_path)
    docs = loader.load()
    return docs

def create_qa(context, num_q, difficulty, previous_questions):
    previous_questions_str = "\n".join(previous_questions) if previous_questions else "None"
    q_a_prompt = f"""
    Create exactly {num_q} multiple-choice questions (MCQs) based solely on the following notes:\n\n{context}\n\n
    Each question must have exactly 4 answer choices labeled A, B, C, and D.
    The difficulty level for all questions is: {difficulty}.
    Do not generate additional questions beyond the specified number ({num_q}).
    Ensure the questions:
    - Cover different topics and sections from the entire document, not just a small portion.
    - Are completely distinct and not reworded versions of the following previous questions:\n{previous_questions_str}\n
    - Explore unique aspects of the content that haven’t been addressed yet.
    - Randomize the position of the correct answer between A, B, C, and D.
    Format the output strictly as follows, with precisely {num_q} questions:

    Q1: <question text> ({difficulty})
    A) <option 1>
    B) <option 2>
    C) <option 3>
    D) <option 4>
    Answer: <correct option>

    Ensure that the correct answer appears randomly in different options A, B, C, or D rather than just at position B. Let's begin:
    """
    if provider == "anthropic":
        return complete_with_anthropic(q_a_prompt)
    response = client.chat.completions.create(
        model=model,
        messages=[{"role": "system", "content": SYSTEM_PROMPT},
                  {"role": "user", "content": q_a_prompt}]
    )
    return response.choices[0].message.content

def run_qa_session(file_path, num_rounds, campaign_id):
    docs = load_paper(file_path)
    difficulties = ["Easy", "Medium", "Hard"]
    qa_list = []
    context = "".join([page.page_content for page in docs])
    previous_questions = []

    for round_num in range(len(difficulties)):
        difficulty = difficulties[min(round_num, len(difficulties)-1)]
        q_a = create_qa(context, num_rounds, difficulty, previous_questions)
        q_a_list = q_a.strip().split("\n\n")[:num_rounds]

        for qa in q_a_list:
            lines = qa.strip().split("\n")
            if len(lines) < 6:
                continue

            question = lines[0].split(f" ({difficulty})")[0].replace("Q", "").replace(":", "").strip()
            question = ' '.join(question.split()[1:])
            options = lines[1:5]
            correct_answer = lines[5].split("Answer:")[-1].strip().upper()

            if question in previous_questions:
                continue

            random.shuffle(options)

            answers = []
            for option in options:
                option_letter = option[0]
                option_text = option[2:].strip()
                answers.append({
                    "answerStr": option_text,
                    "isCorrect": option_letter == correct_answer
                })

            qa_list.append({
                "campaignID": campaign_id,
                "difficulty": difficulty.lower(),
                "questionStr": question,
                "answers": answers
            })
            previous_questions.append(question)

    return qa_list
