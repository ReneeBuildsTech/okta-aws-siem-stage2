import json
import boto3
import os

bedrock = boto3.client("bedrock-runtime", region_name=os.environ["SIEM_AWS_REGION"])
sns = boto3.client("sns", region_name=os.environ["SIEM_AWS_REGION"])

def lambda_handler(event, context):
    # Parse EventBridge event
    detail = event.get("detail", {})
    event_type = detail.get("eventType", "Unknown")
    actor = detail.get("actor", {}).get("login", "Unknown")
    outcome = detail.get("outcome", {}).get("result", "Unknown")
    ip = detail.get("client", {}).get("ipAddress", "Unknown")

    # Build Bedrock prompt
    prompt = f"""You are a SOC analyst. Analyze this Okta security event and provide a concise threat assessment:

Event Type: {event_type}
Actor: {actor}
Outcome: {outcome}
IP Address: {ip}

Respond with: Severity (LOW/MEDIUM/HIGH/CRITICAL), Summary (1 sentence), Recommended Action (1 sentence)."""

    # Call Bedrock
    response = bedrock.invoke_model(
        modelId=os.environ["BEDROCK_MODEL_ID"],
        contentType="application/json",
        accept="application/json",
        body=json.dumps({
            "anthropic_version": "bedrock-2023-05-31",
            "max_tokens": 300,
            "messages": [{"role": "user", "content": prompt}]
        })
    )

    analysis = json.loads(response["body"].read())["content"][0]["text"]

    # Publish to SNS
    sns.publish(
        TopicArn=os.environ["SNS_TOPIC_ARN"],
        Subject=f"SIEM Alert: {event_type} — {outcome}",
        Message=f"Actor: {actor}\nIP: {ip}\n\nAI Analysis:\n{analysis}"
    )

    return {"statusCode": 200, "body": "Alert published"}
