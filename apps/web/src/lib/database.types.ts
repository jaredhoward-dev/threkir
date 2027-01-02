export type Json =
  | string
  | number
  | boolean
  | null
  | { [key: string]: Json | undefined }
  | Json[]

export type Database = {
  graphql_public: {
    Tables: {
      [_ in never]: never
    }
    Views: {
      [_ in never]: never
    }
    Functions: {
      graphql: {
        Args: {
          extensions?: Json
          operationName?: string
          query?: string
          variables?: Json
        }
        Returns: Json
      }
    }
    Enums: {
      [_ in never]: never
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
  public: {
    Tables: {
      account_deletion_receipts: {
        Row: {
          email_hash: string
          sent_at: string
        }
        Insert: {
          email_hash: string
          sent_at?: string
        }
        Update: {
          email_hash?: string
          sent_at?: string
        }
        Relationships: []
      }
      achievements: {
        Row: {
          badge_key: string
          earned_at: string
          id: string
          is_public: boolean
          source_id: string | null
          source_kind: string
          tier: string
          user_id: string
          value_num: number | null
        }
        Insert: {
          badge_key: string
          earned_at?: string
          id?: string
          is_public?: boolean
          source_id?: string | null
          source_kind: string
          tier?: string
          user_id: string
          value_num?: number | null
        }
        Update: {
          badge_key?: string
          earned_at?: string
          id?: string
          is_public?: boolean
          source_id?: string | null
          source_kind?: string
          tier?: string
          user_id?: string
          value_num?: number | null
        }
        Relationships: []
      }
      app_admins: {
        Row: {
          granted_at: string
          granted_by: string | null
          user_id: string
        }
        Insert: {
          granted_at?: string
          granted_by?: string | null
          user_id: string
        }
        Update: {
          granted_at?: string
          granted_by?: string | null
          user_id?: string
        }
        Relationships: []
      }
      app_quota: {
        Row: {
          count: number
          provider: string
          window_kind: string
          window_start: string
        }
        Insert: {
          count?: number
          provider: string
          window_kind: string
          window_start: string
        }
        Update: {
          count?: number
          provider?: string
          window_kind?: string
          window_start?: string
        }
        Relationships: []
      }
      apple_sign_in_tokens: {
        Row: {
          client_id: string
          created_at: string
          refresh_token_secret_id: string
          updated_at: string
          user_id: string
        }
        Insert: {
          client_id: string
          created_at?: string
          refresh_token_secret_id: string
          updated_at?: string
          user_id: string
        }
        Update: {
          client_id?: string
          created_at?: string
          refresh_token_secret_id?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      body_metrics: {
        Row: {
          created_at: string
          id: string
          recorded_at: string
          user_id: string
          weight_kg: number
        }
        Insert: {
          created_at?: string
          id?: string
          recorded_at?: string
          user_id: string
          weight_kg: number
        }
        Update: {
          created_at?: string
          id?: string
          recorded_at?: string
          user_id?: string
          weight_kg?: number
        }
        Relationships: []
      }
      challenge_badges: {
        Row: {
          awarded_at: string
          challenge_id: string
          final_value: number
          id: string
          metric: string
          user_id: string
        }
        Insert: {
          awarded_at?: string
          challenge_id: string
          final_value: number
          id?: string
          metric: string
          user_id: string
        }
        Update: {
          awarded_at?: string
          challenge_id?: string
          final_value?: number
          id?: string
          metric?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenge_badges_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "challenges"
            referencedColumns: ["id"]
          },
        ]
      }
      challenge_participants: {
        Row: {
          challenge_id: string
          completed_at: string | null
          joined_at: string
          team_club_id: string | null
          user_id: string
        }
        Insert: {
          challenge_id: string
          completed_at?: string | null
          joined_at?: string
          team_club_id?: string | null
          user_id: string
        }
        Update: {
          challenge_id?: string
          completed_at?: string | null
          joined_at?: string
          team_club_id?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenge_participants_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "challenges"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_team_club_id_fkey"
            columns: ["team_club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenge_participants_team_club_id_fkey"
            columns: ["team_club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      challenges: {
        Row: {
          activity_type: string | null
          club_id: string | null
          created_at: string
          creator_id: string | null
          description: string | null
          ends_at: string
          goal_value: number | null
          id: string
          is_public: boolean
          metric: string
          park_collection_id: string | null
          park_region_code: string | null
          participant_count: number
          scope: string
          starts_at: string
          title: string
        }
        Insert: {
          activity_type?: string | null
          club_id?: string | null
          created_at?: string
          creator_id?: string | null
          description?: string | null
          ends_at: string
          goal_value?: number | null
          id?: string
          is_public?: boolean
          metric: string
          park_collection_id?: string | null
          park_region_code?: string | null
          participant_count?: number
          scope: string
          starts_at: string
          title: string
        }
        Update: {
          activity_type?: string | null
          club_id?: string | null
          created_at?: string
          creator_id?: string | null
          description?: string | null
          ends_at?: string
          goal_value?: number | null
          id?: string
          is_public?: boolean
          metric?: string
          park_collection_id?: string | null
          park_region_code?: string | null
          participant_count?: number
          scope?: string
          starts_at?: string
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "challenges_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "challenges_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "challenges_park_collection_id_fkey"
            columns: ["park_collection_id"]
            isOneToOne: false
            referencedRelation: "park_collections"
            referencedColumns: ["id"]
          },
        ]
      }
      change_requests: {
        Row: {
          action: string
          after: Json | null
          answered_at: string | null
          answered_in: string | null
          applied_fingerprint: string | null
          before: Json
          client_id: string
          created_at: string
          fingerprint: string
          id: string
          item_date: string | null
          item_id: string
          item_kind: string
          item_name: string | null
          original: Json | null
          payload_hash: string
          request_id: string
          status: string
          user_id: string
        }
        Insert: {
          action: string
          after?: Json | null
          answered_at?: string | null
          answered_in?: string | null
          applied_fingerprint?: string | null
          before: Json
          client_id: string
          created_at?: string
          fingerprint: string
          id?: string
          item_date?: string | null
          item_id: string
          item_kind: string
          item_name?: string | null
          original?: Json | null
          payload_hash: string
          request_id: string
          status?: string
          user_id: string
        }
        Update: {
          action?: string
          after?: Json | null
          answered_at?: string | null
          answered_in?: string | null
          applied_fingerprint?: string | null
          before?: Json
          client_id?: string
          created_at?: string
          fingerprint?: string
          id?: string
          item_date?: string | null
          item_id?: string
          item_kind?: string
          item_name?: string | null
          original?: Json | null
          payload_hash?: string
          request_id?: string
          status?: string
          user_id?: string
        }
        Relationships: []
      }
      checkpoint_crossings: {
        Row: {
          bib: string | null
          body_weight_kg: number | null
          body_weight_pct: number | null
          checkpoint_id: string
          event_id: string
          id: string
          in_time: string | null
          instance_start: string
          medical_hold: boolean
          medical_note: string | null
          out_time: string | null
          recorded_at: string
          recorded_by: string | null
          runner_name: string | null
          updated_at: string
          user_id: string | null
        }
        Insert: {
          bib?: string | null
          body_weight_kg?: number | null
          body_weight_pct?: number | null
          checkpoint_id: string
          event_id: string
          id?: string
          in_time?: string | null
          instance_start: string
          medical_hold?: boolean
          medical_note?: string | null
          out_time?: string | null
          recorded_at?: string
          recorded_by?: string | null
          runner_name?: string | null
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          bib?: string | null
          body_weight_kg?: number | null
          body_weight_pct?: number | null
          checkpoint_id?: string
          event_id?: string
          id?: string
          in_time?: string | null
          instance_start?: string
          medical_hold?: boolean
          medical_note?: string | null
          out_time?: string | null
          recorded_at?: string
          recorded_by?: string | null
          runner_name?: string | null
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "checkpoint_crossings_checkpoint_id_fkey"
            columns: ["checkpoint_id"]
            isOneToOne: false
            referencedRelation: "event_checkpoints"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "checkpoint_crossings_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      club_members: {
        Row: {
          activity_waiver_ack_at: string | null
          club_id: string
          joined_at: string | null
          role: string
          status: string
          user_id: string
        }
        Insert: {
          activity_waiver_ack_at?: string | null
          club_id: string
          joined_at?: string | null
          role?: string
          status?: string
          user_id: string
        }
        Update: {
          activity_waiver_ack_at?: string | null
          club_id?: string
          joined_at?: string | null
          role?: string
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "club_members_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "club_members_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      club_photos: {
        Row: {
          caption: string | null
          club_id: string
          created_at: string
          id: string
          owner_id: string
          position_idx: number
          storage_path: string
          thumb_512_path: string | null
        }
        Insert: {
          caption?: string | null
          club_id: string
          created_at?: string
          id?: string
          owner_id: string
          position_idx?: number
          storage_path: string
          thumb_512_path?: string | null
        }
        Update: {
          caption?: string | null
          club_id?: string
          created_at?: string
          id?: string
          owner_id?: string
          position_idx?: number
          storage_path?: string
          thumb_512_path?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "club_photos_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "club_photos_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      club_posts: {
        Row: {
          author_id: string
          body: string
          club_id: string
          created_at: string | null
          event_id: string | null
          event_instance_start: string | null
          id: string
          parent_post_id: string | null
        }
        Insert: {
          author_id: string
          body: string
          club_id: string
          created_at?: string | null
          event_id?: string | null
          event_instance_start?: string | null
          id?: string
          parent_post_id?: string | null
        }
        Update: {
          author_id?: string
          body?: string
          club_id?: string
          created_at?: string | null
          event_id?: string | null
          event_instance_start?: string | null
          id?: string
          parent_post_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "club_posts_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "club_posts_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "club_posts_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "club_posts_parent_post_id_fkey"
            columns: ["parent_post_id"]
            isOneToOne: false
            referencedRelation: "club_posts"
            referencedColumns: ["id"]
          },
        ]
      }
      club_verification_audit: {
        Row: {
          action: string
          actor_id: string | null
          club_id: string | null
          club_name: string
          created_at: string
          detail: string | null
          id: number
          request_id: string | null
        }
        Insert: {
          action: string
          actor_id?: string | null
          club_id?: string | null
          club_name: string
          created_at?: string
          detail?: string | null
          id?: never
          request_id?: string | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          club_id?: string | null
          club_name?: string
          created_at?: string
          detail?: string | null
          id?: never
          request_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "club_verification_audit_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "club_verification_audit_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "club_verification_audit_request_id_fkey"
            columns: ["request_id"]
            isOneToOne: false
            referencedRelation: "club_verification_requests"
            referencedColumns: ["id"]
          },
        ]
      }
      club_verification_email_challenges: {
        Row: {
          address: string
          expires_at: string
          request_id: string
          sent_at: string
          token_hash: string
        }
        Insert: {
          address: string
          expires_at: string
          request_id: string
          sent_at?: string
          token_hash: string
        }
        Update: {
          address?: string
          expires_at?: string
          request_id?: string
          sent_at?: string
          token_hash?: string
        }
        Relationships: [
          {
            foreignKeyName: "club_verification_email_challenges_request_id_fkey"
            columns: ["request_id"]
            isOneToOne: true
            referencedRelation: "club_verification_requests"
            referencedColumns: ["id"]
          },
        ]
      }
      club_verification_requests: {
        Row: {
          check_failures: number
          close_reason: string | null
          closed_at: string | null
          closed_by: string | null
          club_id: string
          created_at: string
          decided_at: string | null
          decided_by: string | null
          decision_reason: string | null
          domain: string
          id: string
          last_checked_at: string | null
          note: string | null
          organisation: string
          proof_detail: string | null
          proof_method: string | null
          proof_verified_at: string | null
          status: string
          submitted_by: string | null
          token: string
        }
        Insert: {
          check_failures?: number
          close_reason?: string | null
          closed_at?: string | null
          closed_by?: string | null
          club_id: string
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          decision_reason?: string | null
          domain: string
          id?: string
          last_checked_at?: string | null
          note?: string | null
          organisation: string
          proof_detail?: string | null
          proof_method?: string | null
          proof_verified_at?: string | null
          status?: string
          submitted_by?: string | null
          token?: string
        }
        Update: {
          check_failures?: number
          close_reason?: string | null
          closed_at?: string | null
          closed_by?: string | null
          club_id?: string
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          decision_reason?: string | null
          domain?: string
          id?: string
          last_checked_at?: string | null
          note?: string | null
          organisation?: string
          proof_detail?: string | null
          proof_method?: string | null
          proof_verified_at?: string | null
          status?: string
          submitted_by?: string | null
          token?: string
        }
        Relationships: [
          {
            foreignKeyName: "club_verification_requests_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "club_verification_requests_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      clubs: {
        Row: {
          avatar_url: string | null
          created_at: string | null
          description: string | null
          facebook_url: string | null
          id: string
          instagram_url: string | null
          invite_token: string | null
          is_public: boolean | null
          is_verified: boolean
          join_policy: string
          kind: string
          location_label: string | null
          location_point: unknown
          member_count: number
          name: string
          owner_id: string
          requires_activity_waiver: boolean
          shadow_hidden: boolean
          slug: string
          strava_club_id: number | null
          strava_url: string | null
          updated_at: string | null
          website_url: string | null
        }
        Insert: {
          avatar_url?: string | null
          created_at?: string | null
          description?: string | null
          facebook_url?: string | null
          id?: string
          instagram_url?: string | null
          invite_token?: string | null
          is_public?: boolean | null
          is_verified?: boolean
          join_policy?: string
          kind?: string
          location_label?: string | null
          location_point?: unknown
          member_count?: number
          name: string
          owner_id: string
          requires_activity_waiver?: boolean
          shadow_hidden?: boolean
          slug: string
          strava_club_id?: number | null
          strava_url?: string | null
          updated_at?: string | null
          website_url?: string | null
        }
        Update: {
          avatar_url?: string | null
          created_at?: string | null
          description?: string | null
          facebook_url?: string | null
          id?: string
          instagram_url?: string | null
          invite_token?: string | null
          is_public?: boolean | null
          is_verified?: boolean
          join_policy?: string
          kind?: string
          location_label?: string | null
          location_point?: unknown
          member_count?: number
          name?: string
          owner_id?: string
          requires_activity_waiver?: boolean
          shadow_hidden?: boolean
          slug?: string
          strava_club_id?: number | null
          strava_url?: string | null
          updated_at?: string | null
          website_url?: string | null
        }
        Relationships: []
      }
      coach_athletes: {
        Row: {
          accepted_at: string | null
          ai_assist_consent_at: string | null
          ai_assist_consent_version: number | null
          athlete_id: string | null
          coach_id: string
          created_at: string
          ended_at: string | null
          id: string
          invite_token: string
          note: string | null
          status: string
        }
        Insert: {
          accepted_at?: string | null
          ai_assist_consent_at?: string | null
          ai_assist_consent_version?: number | null
          athlete_id?: string | null
          coach_id: string
          created_at?: string
          ended_at?: string | null
          id?: string
          invite_token: string
          note?: string | null
          status?: string
        }
        Update: {
          accepted_at?: string | null
          ai_assist_consent_at?: string | null
          ai_assist_consent_version?: number | null
          athlete_id?: string | null
          coach_id?: string
          created_at?: string
          ended_at?: string | null
          id?: string
          invite_token?: string
          note?: string | null
          status?: string
        }
        Relationships: []
      }
      coach_messages: {
        Row: {
          archived_at: string | null
          content: string
          created_at: string
          id: string
          plan_id: string | null
          reaction: string | null
          role: string
          user_id: string
        }
        Insert: {
          archived_at?: string | null
          content: string
          created_at?: string
          id?: string
          plan_id?: string | null
          reaction?: string | null
          role: string
          user_id: string
        }
        Update: {
          archived_at?: string | null
          content?: string
          created_at?: string
          id?: string
          plan_id?: string | null
          reaction?: string | null
          role?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "coach_messages_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      conversation_participants: {
        Row: {
          archived_at: string | null
          conversation_id: string
          hidden_before: string | null
          invited_at: string | null
          invited_by: string | null
          joined_at: string
          last_read_at: string | null
          left_at: string | null
          marked_unread_at: string | null
          membership_state: string
          muted_at: string | null
          removed_by: string | null
          request_state: string | null
          requested_at: string | null
          role: string | null
          user_id: string
        }
        Insert: {
          archived_at?: string | null
          conversation_id: string
          hidden_before?: string | null
          invited_at?: string | null
          invited_by?: string | null
          joined_at?: string
          last_read_at?: string | null
          left_at?: string | null
          marked_unread_at?: string | null
          membership_state?: string
          muted_at?: string | null
          removed_by?: string | null
          request_state?: string | null
          requested_at?: string | null
          role?: string | null
          user_id: string
        }
        Update: {
          archived_at?: string | null
          conversation_id?: string
          hidden_before?: string | null
          invited_at?: string | null
          invited_by?: string | null
          joined_at?: string
          last_read_at?: string | null
          left_at?: string | null
          marked_unread_at?: string | null
          membership_state?: string
          muted_at?: string | null
          removed_by?: string | null
          request_state?: string | null
          requested_at?: string | null
          role?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "conversation_participants_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversations"
            referencedColumns: ["id"]
          },
        ]
      }
      conversations: {
        Row: {
          created_at: string
          created_by: string | null
          id: string
          kind: string
          title: string | null
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          id?: string
          kind?: string
          title?: string | null
        }
        Update: {
          created_at?: string
          created_by?: string | null
          id?: string
          kind?: string
          title?: string | null
        }
        Relationships: []
      }
      course_alerts: {
        Row: {
          author_id: string | null
          club_id: string
          created_at: string
          id: string
          kind: string
          listing_id: string | null
          message: string
          route_id: string | null
        }
        Insert: {
          author_id?: string | null
          club_id: string
          created_at?: string
          id?: string
          kind: string
          listing_id?: string | null
          message: string
          route_id?: string | null
        }
        Update: {
          author_id?: string | null
          club_id?: string
          created_at?: string
          id?: string
          kind?: string
          listing_id?: string | null
          message?: string
          route_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "course_alerts_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "course_alerts_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "course_alerts_listing_id_fkey"
            columns: ["listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "course_alerts_listing_id_fkey"
            columns: ["listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "course_alerts_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "course_alerts_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "course_alerts_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "course_alerts_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      data_export_jobs: {
        Row: {
          complete: boolean | null
          created_at: string
          error_code: string | null
          finished_at: string | null
          format: string
          id: string
          notified_at: string | null
          object_path: string | null
          run_count: number | null
          started_at: string | null
          status: string
          total_runs: number | null
          updated_at: string
          user_id: string
        }
        Insert: {
          complete?: boolean | null
          created_at?: string
          error_code?: string | null
          finished_at?: string | null
          format: string
          id?: string
          notified_at?: string | null
          object_path?: string | null
          run_count?: number | null
          started_at?: string | null
          status?: string
          total_runs?: number | null
          updated_at?: string
          user_id: string
        }
        Update: {
          complete?: boolean | null
          created_at?: string
          error_code?: string | null
          finished_at?: string | null
          format?: string
          id?: string
          notified_at?: string | null
          object_path?: string | null
          run_count?: number | null
          started_at?: string | null
          status?: string
          total_runs?: number | null
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      deleted_items: {
        Row: {
          content: Json
          deleted_at: string
          internal: Json
          item_date: string | null
          item_id: string
          item_kind: string
          links: Json
          name: string | null
          user_id: string
        }
        Insert: {
          content: Json
          deleted_at?: string
          internal?: Json
          item_date?: string | null
          item_id: string
          item_kind: string
          links?: Json
          name?: string | null
          user_id: string
        }
        Update: {
          content?: Json
          deleted_at?: string
          internal?: Json
          item_date?: string | null
          item_id?: string
          item_kind?: string
          links?: Json
          name?: string | null
          user_id?: string
        }
        Relationships: []
      }
      deletion_audit_log: {
        Row: {
          deleted_at: string
          hashed_user_id: string
          id: number
          notes: string | null
          result: string
          third_party_outcomes: Json | null
        }
        Insert: {
          deleted_at?: string
          hashed_user_id: string
          id?: number
          notes?: string | null
          result: string
          third_party_outcomes?: Json | null
        }
        Update: {
          deleted_at?: string
          hashed_user_id?: string
          id?: number
          notes?: string | null
          result?: string
          third_party_outcomes?: Json | null
        }
        Relationships: []
      }
      device_tokens: {
        Row: {
          app_version: string | null
          created_at: string
          id: string
          is_notifications_enabled: boolean
          last_seen_at: string
          locale: string | null
          platform: string
          token: string
          updated_at: string
          user_id: string
        }
        Insert: {
          app_version?: string | null
          created_at?: string
          id?: string
          is_notifications_enabled?: boolean
          last_seen_at?: string
          locale?: string | null
          platform: string
          token: string
          updated_at?: string
          user_id: string
        }
        Update: {
          app_version?: string | null
          created_at?: string
          id?: string
          is_notifications_enabled?: boolean
          last_seen_at?: string
          locale?: string | null
          platform?: string
          token?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      direct_message_images: {
        Row: {
          created_at: string
          height: number | null
          id: string
          message_id: string | null
          owner_id: string | null
          processed_at: string | null
          status: string
          storage_path: string
          upload_path: string
          width: number | null
        }
        Insert: {
          created_at?: string
          height?: number | null
          id?: string
          message_id?: string | null
          owner_id?: string | null
          processed_at?: string | null
          status?: string
          storage_path: string
          upload_path: string
          width?: number | null
        }
        Update: {
          created_at?: string
          height?: number | null
          id?: string
          message_id?: string | null
          owner_id?: string | null
          processed_at?: string | null
          status?: string
          storage_path?: string
          upload_path?: string
          width?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "direct_message_images_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: true
            referencedRelation: "direct_messages"
            referencedColumns: ["id"]
          },
        ]
      }
      direct_message_reactions: {
        Row: {
          created_at: string
          message_id: string
          reaction: string
          user_id: string
        }
        Insert: {
          created_at?: string
          message_id: string
          reaction: string
          user_id: string
        }
        Update: {
          created_at?: string
          message_id?: string
          reaction?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "direct_message_reactions_message_id_fkey"
            columns: ["message_id"]
            isOneToOne: false
            referencedRelation: "direct_messages"
            referencedColumns: ["id"]
          },
        ]
      }
      direct_messages: {
        Row: {
          body: string | null
          coach_message_id: string | null
          conversation_id: string
          created_at: string
          deleted_partner_key: string | null
          edited_at: string | null
          id: string
          image_id: string | null
          is_group: boolean
          kind: string
          original_body: string | null
          read_at: string | null
          recipient_id: string | null
          route_id: string | null
          seen_at: string | null
          sender_id: string
          unsent_at: string | null
        }
        Insert: {
          body?: string | null
          coach_message_id?: string | null
          conversation_id: string
          created_at?: string
          deleted_partner_key?: string | null
          edited_at?: string | null
          id?: string
          image_id?: string | null
          is_group?: boolean
          kind?: string
          original_body?: string | null
          read_at?: string | null
          recipient_id?: string | null
          route_id?: string | null
          seen_at?: string | null
          sender_id: string
          unsent_at?: string | null
        }
        Update: {
          body?: string | null
          coach_message_id?: string | null
          conversation_id?: string
          created_at?: string
          deleted_partner_key?: string | null
          edited_at?: string | null
          id?: string
          image_id?: string | null
          is_group?: boolean
          kind?: string
          original_body?: string | null
          read_at?: string | null
          recipient_id?: string | null
          route_id?: string | null
          seen_at?: string | null
          sender_id?: string
          unsent_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "direct_messages_coach_message_id_fkey"
            columns: ["coach_message_id"]
            isOneToOne: false
            referencedRelation: "coach_messages"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "direct_messages_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "direct_messages_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "direct_messages_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "direct_messages_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "direct_messages_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      donations: {
        Row: {
          amount_cents: number
          client_request_id: string | null
          created_at: string
          currency: string
          display_name: string | null
          donor_user_id: string | null
          fundraiser_id: string
          id: string
          is_anonymous: boolean
          message: string | null
          owner_user_id: string
          paid_at: string | null
          platform_fee_cents: number
          refunded_at: string | null
          refunded_cents: number
          status: string
          stripe_checkout_session_id: string | null
          stripe_payment_intent_id: string | null
        }
        Insert: {
          amount_cents: number
          client_request_id?: string | null
          created_at?: string
          currency?: string
          display_name?: string | null
          donor_user_id?: string | null
          fundraiser_id: string
          id?: string
          is_anonymous?: boolean
          message?: string | null
          owner_user_id: string
          paid_at?: string | null
          platform_fee_cents?: number
          refunded_at?: string | null
          refunded_cents?: number
          status?: string
          stripe_checkout_session_id?: string | null
          stripe_payment_intent_id?: string | null
        }
        Update: {
          amount_cents?: number
          client_request_id?: string | null
          created_at?: string
          currency?: string
          display_name?: string | null
          donor_user_id?: string | null
          fundraiser_id?: string
          id?: string
          is_anonymous?: boolean
          message?: string | null
          owner_user_id?: string
          paid_at?: string | null
          platform_fee_cents?: number
          refunded_at?: string | null
          refunded_cents?: number
          status?: string
          stripe_checkout_session_id?: string | null
          stripe_payment_intent_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "donations_fundraiser_id_fkey"
            columns: ["fundraiser_id"]
            isOneToOne: false
            referencedRelation: "fundraisers"
            referencedColumns: ["id"]
          },
        ]
      }
      email_suppressions: {
        Row: {
          created_at: string
          email: string
          reason: string
        }
        Insert: {
          created_at?: string
          email: string
          reason: string
        }
        Update: {
          created_at?: string
          email?: string
          reason?: string
        }
        Relationships: []
      }
      event_attendees: {
        Row: {
          attendance: string | null
          course_id: string | null
          event_id: string
          instance_start: string
          joined_at: string | null
          offer_expires_at: string | null
          order_id: string | null
          status: string
          user_id: string
        }
        Insert: {
          attendance?: string | null
          course_id?: string | null
          event_id: string
          instance_start: string
          joined_at?: string | null
          offer_expires_at?: string | null
          order_id?: string | null
          status?: string
          user_id: string
        }
        Update: {
          attendance?: string | null
          course_id?: string | null
          event_id?: string
          instance_start?: string
          joined_at?: string | null
          offer_expires_at?: string | null
          order_id?: string | null
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "event_attendees_course_id_fkey"
            columns: ["course_id"]
            isOneToOne: false
            referencedRelation: "event_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_attendees_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_attendees_order_id_fkey"
            columns: ["order_id"]
            isOneToOne: false
            referencedRelation: "event_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      event_checkpoints: {
        Row: {
          created_at: string
          created_by: string | null
          cutoff_clock: string | null
          cutoff_elapsed_s: number | null
          event_id: string
          id: string
          name: string
          ordinal: number
          position_m: number | null
          requires_weigh_in: boolean
          route_marker_id: string | null
          updated_at: string
        }
        Insert: {
          created_at?: string
          created_by?: string | null
          cutoff_clock?: string | null
          cutoff_elapsed_s?: number | null
          event_id: string
          id?: string
          name: string
          ordinal: number
          position_m?: number | null
          requires_weigh_in?: boolean
          route_marker_id?: string | null
          updated_at?: string
        }
        Update: {
          created_at?: string
          created_by?: string | null
          cutoff_clock?: string | null
          cutoff_elapsed_s?: number | null
          event_id?: string
          id?: string
          name?: string
          ordinal?: number
          position_m?: number | null
          requires_weigh_in?: boolean
          route_marker_id?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "event_checkpoints_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_checkpoints_route_marker_id_fkey"
            columns: ["route_marker_id"]
            isOneToOne: false
            referencedRelation: "route_markers"
            referencedColumns: ["id"]
          },
        ]
      }
      event_courses: {
        Row: {
          created_at: string
          distance_m: number | null
          event_id: string
          finish_gate_bearing_deg: number | null
          finish_gate_half_width_m: number | null
          finish_gate_lat: number | null
          finish_gate_lng: number | null
          finish_gate_source: string | null
          finish_lat: number | null
          finish_line_self_cross: boolean
          finish_lng: number | null
          id: string
          name: string
          route_id: string | null
          sort_order: number
          start_gate_bearing_deg: number | null
          start_gate_half_width_m: number | null
          start_gate_lat: number | null
          start_gate_lng: number | null
          start_gate_source: string | null
          start_lat: number | null
          start_lng: number | null
        }
        Insert: {
          created_at?: string
          distance_m?: number | null
          event_id: string
          finish_gate_bearing_deg?: number | null
          finish_gate_half_width_m?: number | null
          finish_gate_lat?: number | null
          finish_gate_lng?: number | null
          finish_gate_source?: string | null
          finish_lat?: number | null
          finish_line_self_cross?: boolean
          finish_lng?: number | null
          id?: string
          name: string
          route_id?: string | null
          sort_order?: number
          start_gate_bearing_deg?: number | null
          start_gate_half_width_m?: number | null
          start_gate_lat?: number | null
          start_gate_lng?: number | null
          start_gate_source?: string | null
          start_lat?: number | null
          start_lng?: number | null
        }
        Update: {
          created_at?: string
          distance_m?: number | null
          event_id?: string
          finish_gate_bearing_deg?: number | null
          finish_gate_half_width_m?: number | null
          finish_gate_lat?: number | null
          finish_gate_lng?: number | null
          finish_gate_source?: string | null
          finish_lat?: number | null
          finish_line_self_cross?: boolean
          finish_lng?: number | null
          id?: string
          name?: string
          route_id?: string | null
          sort_order?: number
          start_gate_bearing_deg?: number | null
          start_gate_half_width_m?: number | null
          start_gate_lat?: number | null
          start_gate_lng?: number | null
          start_gate_source?: string | null
          start_lat?: number | null
          start_lng?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "event_courses_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "event_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      event_exceptions: {
        Row: {
          cancelled_at: string
          cancelled_by: string | null
          event_id: string
          instance_start: string
          reason: string | null
        }
        Insert: {
          cancelled_at?: string
          cancelled_by?: string | null
          event_id: string
          instance_start: string
          reason?: string | null
        }
        Update: {
          cancelled_at?: string
          cancelled_by?: string | null
          event_id?: string
          instance_start?: string
          reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_exceptions_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      event_orders: {
        Row: {
          amount_cents: number
          buyer_user_id: string
          created_at: string
          currency: string
          date_dropped_at: string | null
          event_id: string
          host_user_id: string | null
          id: string
          instance_start: string
          paid_at: string | null
          platform_fee_cents: number
          refund_attempt: number
          refund_initiated_at: string | null
          refund_owed_at: string | null
          refund_policy: string | null
          refunded_at: string | null
          reserved_until: string | null
          seated_at: string | null
          status: string
          stripe_checkout_session_id: string | null
          stripe_payment_intent_id: string | null
          unseated_reason: string | null
        }
        Insert: {
          amount_cents: number
          buyer_user_id: string
          created_at?: string
          currency?: string
          date_dropped_at?: string | null
          event_id: string
          host_user_id?: string | null
          id?: string
          instance_start: string
          paid_at?: string | null
          platform_fee_cents?: number
          refund_attempt?: number
          refund_initiated_at?: string | null
          refund_owed_at?: string | null
          refund_policy?: string | null
          refunded_at?: string | null
          reserved_until?: string | null
          seated_at?: string | null
          status?: string
          stripe_checkout_session_id?: string | null
          stripe_payment_intent_id?: string | null
          unseated_reason?: string | null
        }
        Update: {
          amount_cents?: number
          buyer_user_id?: string
          created_at?: string
          currency?: string
          date_dropped_at?: string | null
          event_id?: string
          host_user_id?: string | null
          id?: string
          instance_start?: string
          paid_at?: string | null
          platform_fee_cents?: number
          refund_attempt?: number
          refund_initiated_at?: string | null
          refund_owed_at?: string | null
          refund_policy?: string | null
          refunded_at?: string | null
          reserved_until?: string | null
          seated_at?: string | null
          status?: string
          stripe_checkout_session_id?: string | null
          stripe_payment_intent_id?: string | null
          unseated_reason?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_orders_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      event_pricing: {
        Row: {
          created_at: string
          currency: string
          event_id: string
          instance_start: string | null
          modality: string
          price_cents: number
          refund_policy: string
          sales_close_offset_minutes: number
          updated_at: string
        }
        Insert: {
          created_at?: string
          currency?: string
          event_id: string
          instance_start?: string | null
          modality?: string
          price_cents: number
          refund_policy?: string
          sales_close_offset_minutes?: number
          updated_at?: string
        }
        Update: {
          created_at?: string
          currency?: string
          event_id?: string
          instance_start?: string | null
          modality?: string
          price_cents?: number
          refund_policy?: string
          sales_close_offset_minutes?: number
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "event_pricing_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      event_result_claims: {
        Row: {
          claimant_id: string
          created_at: string
          decided_at: string | null
          decided_by: string | null
          id: string
          result_id: string
          status: string
        }
        Insert: {
          claimant_id: string
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          id?: string
          result_id: string
          status?: string
        }
        Update: {
          claimant_id?: string
          created_at?: string
          decided_at?: string | null
          decided_by?: string | null
          id?: string
          result_id?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "event_result_claims_result_id_fkey"
            columns: ["result_id"]
            isOneToOne: false
            referencedRelation: "event_results"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_result_claims_result_id_fkey"
            columns: ["result_id"]
            isOneToOne: false
            referencedRelation: "event_results_redacted"
            referencedColumns: ["id"]
          },
        ]
      }
      event_results: {
        Row: {
          age_grade_pct: number | null
          bib: string | null
          chip_time_s: number | null
          clock_offset_ms: number | null
          course_id: string | null
          created_at: string
          distance_m: number
          duration_s: number
          event_id: string
          finish_at: string | null
          finish_detection: string | null
          finish_method: string | null
          finisher_name: string | null
          finisher_status: string
          gun_time_s: number | null
          id: string
          instance_start: string
          needs_review: boolean
          note: string | null
          organiser_approved: boolean
          organiser_approved_at: string | null
          organiser_approved_by: string | null
          rank: number | null
          run_id: string | null
          start_at: string | null
          start_detection: string | null
          updated_at: string
          user_id: string | null
        }
        Insert: {
          age_grade_pct?: number | null
          bib?: string | null
          chip_time_s?: number | null
          clock_offset_ms?: number | null
          course_id?: string | null
          created_at?: string
          distance_m: number
          duration_s: number
          event_id: string
          finish_at?: string | null
          finish_detection?: string | null
          finish_method?: string | null
          finisher_name?: string | null
          finisher_status?: string
          gun_time_s?: number | null
          id?: string
          instance_start: string
          needs_review?: boolean
          note?: string | null
          organiser_approved?: boolean
          organiser_approved_at?: string | null
          organiser_approved_by?: string | null
          rank?: number | null
          run_id?: string | null
          start_at?: string | null
          start_detection?: string | null
          updated_at?: string
          user_id?: string | null
        }
        Update: {
          age_grade_pct?: number | null
          bib?: string | null
          chip_time_s?: number | null
          clock_offset_ms?: number | null
          course_id?: string | null
          created_at?: string
          distance_m?: number
          duration_s?: number
          event_id?: string
          finish_at?: string | null
          finish_detection?: string | null
          finish_method?: string | null
          finisher_name?: string | null
          finisher_status?: string
          gun_time_s?: number | null
          id?: string
          instance_start?: string
          needs_review?: boolean
          note?: string | null
          organiser_approved?: boolean
          organiser_approved_at?: string | null
          organiser_approved_by?: string | null
          rank?: number | null
          run_id?: string | null
          start_at?: string | null
          start_detection?: string | null
          updated_at?: string
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_results_course_id_fkey"
            columns: ["course_id"]
            isOneToOne: false
            referencedRelation: "event_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_results_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_results_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_results_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_results_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_results_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      events: {
        Row: {
          author_id: string
          capacity: number | null
          category: string
          club_id: string
          created_at: string | null
          description: string | null
          discipline: string | null
          distance_m: number | null
          duration_min: number | null
          gym_routine_id: string | null
          gym_template: Json | null
          host_user_id: string | null
          id: string
          is_public: boolean
          meet_label: string | null
          meet_lat: number | null
          meet_lng: number | null
          pace_target_sec: number | null
          park_course_id: string | null
          race_auto_approve: boolean | null
          race_scheduled_offset_s: number | null
          race_start_mode: string
          race_window_length_s: number | null
          race_window_open_offset_s: number | null
          recurrence_byday: string[] | null
          recurrence_count: number | null
          recurrence_freq: string | null
          recurrence_until: string | null
          route_id: string | null
          session_plan_id: string | null
          starts_at: string
          timezone: string | null
          title: string
          updated_at: string | null
        }
        Insert: {
          author_id: string
          capacity?: number | null
          category?: string
          club_id: string
          created_at?: string | null
          description?: string | null
          discipline?: string | null
          distance_m?: number | null
          duration_min?: number | null
          gym_routine_id?: string | null
          gym_template?: Json | null
          host_user_id?: string | null
          id?: string
          is_public?: boolean
          meet_label?: string | null
          meet_lat?: number | null
          meet_lng?: number | null
          pace_target_sec?: number | null
          park_course_id?: string | null
          race_auto_approve?: boolean | null
          race_scheduled_offset_s?: number | null
          race_start_mode?: string
          race_window_length_s?: number | null
          race_window_open_offset_s?: number | null
          recurrence_byday?: string[] | null
          recurrence_count?: number | null
          recurrence_freq?: string | null
          recurrence_until?: string | null
          route_id?: string | null
          session_plan_id?: string | null
          starts_at: string
          timezone?: string | null
          title: string
          updated_at?: string | null
        }
        Update: {
          author_id?: string
          capacity?: number | null
          category?: string
          club_id?: string
          created_at?: string | null
          description?: string | null
          discipline?: string | null
          distance_m?: number | null
          duration_min?: number | null
          gym_routine_id?: string | null
          gym_template?: Json | null
          host_user_id?: string | null
          id?: string
          is_public?: boolean
          meet_label?: string | null
          meet_lat?: number | null
          meet_lng?: number | null
          pace_target_sec?: number | null
          park_course_id?: string | null
          race_auto_approve?: boolean | null
          race_scheduled_offset_s?: number | null
          race_start_mode?: string
          race_window_length_s?: number | null
          race_window_open_offset_s?: number | null
          recurrence_byday?: string[] | null
          recurrence_count?: number | null
          recurrence_freq?: string | null
          recurrence_until?: string | null
          route_id?: string | null
          session_plan_id?: string | null
          starts_at?: string
          timezone?: string | null
          title?: string
          updated_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "events_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "events_gym_routine_id_fkey"
            columns: ["gym_routine_id"]
            isOneToOne: false
            referencedRelation: "gym_routines"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_gym_routine_id_fkey"
            columns: ["gym_routine_id"]
            isOneToOne: false
            referencedRelation: "public_gym_routines"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "events_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "events_session_plan_id_fkey"
            columns: ["session_plan_id"]
            isOneToOne: false
            referencedRelation: "session_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      exercises: {
        Row: {
          author_id: string | null
          category: string
          created_at: string
          external_id: string | null
          id: string
          last_modified_at: string
          modality: string
          name: string
          name_key: string
        }
        Insert: {
          author_id?: string | null
          category?: string
          created_at?: string
          external_id?: string | null
          id?: string
          last_modified_at?: string
          modality?: string
          name: string
          name_key?: string
        }
        Update: {
          author_id?: string | null
          category?: string
          created_at?: string
          external_id?: string | null
          id?: string
          last_modified_at?: string
          modality?: string
          name?: string
          name_key?: string
        }
        Relationships: []
      }
      fitness_snapshots: {
        Row: {
          acute_load: number | null
          chronic_load: number | null
          computed_at: string
          created_at: string
          id: string
          notes: string | null
          qualifying_run_count: number
          snapshot_day: string | null
          source: string
          training_stress_bal: number | null
          user_id: string
          vdot: number | null
          vo2_max: number | null
        }
        Insert: {
          acute_load?: number | null
          chronic_load?: number | null
          computed_at?: string
          created_at?: string
          id?: string
          notes?: string | null
          qualifying_run_count?: number
          snapshot_day?: string | null
          source?: string
          training_stress_bal?: number | null
          user_id: string
          vdot?: number | null
          vo2_max?: number | null
        }
        Update: {
          acute_load?: number | null
          chronic_load?: number | null
          computed_at?: string
          created_at?: string
          id?: string
          notes?: string | null
          qualifying_run_count?: number
          snapshot_day?: string | null
          source?: string
          training_stress_bal?: number | null
          user_id?: string
          vdot?: number | null
          vo2_max?: number | null
        }
        Relationships: []
      }
      follow_requests: {
        Row: {
          requested_at: string
          requester_id: string
          target_id: string
        }
        Insert: {
          requested_at?: string
          requester_id: string
          target_id: string
        }
        Update: {
          requested_at?: string
          requester_id?: string
          target_id?: string
        }
        Relationships: []
      }
      food_log: {
        Row: {
          calories: number | null
          carbs_g: number | null
          cholesterol_mg: number | null
          created_at: string
          external_id: string | null
          fat_g: number | null
          fiber_g: number | null
          id: string
          is_estimate: boolean
          is_public: boolean
          item_name: string
          last_modified_at: string
          logged_by_connector: boolean
          meal_slot: string | null
          product_ref: string | null
          protein_g: number | null
          saturated_fat_g: number | null
          sodium_mg: number | null
          started_at: string
          sugar_g: number | null
          user_id: string
        }
        Insert: {
          calories?: number | null
          carbs_g?: number | null
          cholesterol_mg?: number | null
          created_at?: string
          external_id?: string | null
          fat_g?: number | null
          fiber_g?: number | null
          id?: string
          is_estimate?: boolean
          is_public?: boolean
          item_name: string
          last_modified_at?: string
          logged_by_connector?: boolean
          meal_slot?: string | null
          product_ref?: string | null
          protein_g?: number | null
          saturated_fat_g?: number | null
          sodium_mg?: number | null
          started_at?: string
          sugar_g?: number | null
          user_id: string
        }
        Update: {
          calories?: number | null
          carbs_g?: number | null
          cholesterol_mg?: number | null
          created_at?: string
          external_id?: string | null
          fat_g?: number | null
          fiber_g?: number | null
          id?: string
          is_estimate?: boolean
          is_public?: boolean
          item_name?: string
          last_modified_at?: string
          logged_by_connector?: boolean
          meal_slot?: string | null
          product_ref?: string | null
          protein_g?: number | null
          saturated_fat_g?: number | null
          sodium_mg?: number | null
          started_at?: string
          sugar_g?: number | null
          user_id?: string
        }
        Relationships: []
      }
      fundraisers: {
        Row: {
          charity_name: string
          charity_url: string | null
          created_at: string
          currency: string
          event_id: string | null
          goal_cents: number
          id: string
          owner_user_id: string
          run_id: string | null
          status: string
          story: string | null
          title: string
          updated_at: string
        }
        Insert: {
          charity_name: string
          charity_url?: string | null
          created_at?: string
          currency?: string
          event_id?: string | null
          goal_cents: number
          id?: string
          owner_user_id: string
          run_id?: string | null
          status?: string
          story?: string | null
          title: string
          updated_at?: string
        }
        Update: {
          charity_name?: string
          charity_url?: string | null
          created_at?: string
          currency?: string
          event_id?: string | null
          goal_cents?: number
          id?: string
          owner_user_id?: string
          run_id?: string | null
          status?: string
          story?: string | null
          title?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "fundraisers_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fundraisers_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fundraisers_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fundraisers_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "fundraisers_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      gear: {
        Row: {
          brand: string | null
          created_at: string
          id: string
          is_default: boolean
          kind: string
          model: string | null
          name: string
          notes: string | null
          owner_id: string
          purchased_at: string | null
          retired_at: string | null
          strava_gear_id: string | null
          target_distance_m: number | null
          updated_at: string
        }
        Insert: {
          brand?: string | null
          created_at?: string
          id?: string
          is_default?: boolean
          kind: string
          model?: string | null
          name: string
          notes?: string | null
          owner_id: string
          purchased_at?: string | null
          retired_at?: string | null
          strava_gear_id?: string | null
          target_distance_m?: number | null
          updated_at?: string
        }
        Update: {
          brand?: string | null
          created_at?: string
          id?: string
          is_default?: boolean
          kind?: string
          model?: string | null
          name?: string
          notes?: string | null
          owner_id?: string
          purchased_at?: string | null
          retired_at?: string | null
          strava_gear_id?: string | null
          target_distance_m?: number | null
          updated_at?: string
        }
        Relationships: []
      }
      gear_rotation_members: {
        Row: {
          created_at: string
          gear_id: string
          rotation_id: string
        }
        Insert: {
          created_at?: string
          gear_id: string
          rotation_id: string
        }
        Update: {
          created_at?: string
          gear_id?: string
          rotation_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "gear_rotation_members_gear_id_fkey"
            columns: ["gear_id"]
            isOneToOne: false
            referencedRelation: "gear"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gear_rotation_members_gear_id_fkey"
            columns: ["gear_id"]
            isOneToOne: false
            referencedRelation: "gear_with_distance"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gear_rotation_members_rotation_id_fkey"
            columns: ["rotation_id"]
            isOneToOne: false
            referencedRelation: "gear_rotations"
            referencedColumns: ["id"]
          },
        ]
      }
      gear_rotations: {
        Row: {
          created_at: string
          id: string
          name: string
          owner_id: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          id?: string
          name: string
          owner_id: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          id?: string
          name?: string
          owner_id?: string
          updated_at?: string
        }
        Relationships: []
      }
      gear_wear_logs: {
        Row: {
          area: string | null
          created_at: string
          gear_id: string
          id: string
          logged_on: string
          note: string
          owner_id: string
          updated_at: string
        }
        Insert: {
          area?: string | null
          created_at?: string
          gear_id: string
          id?: string
          logged_on?: string
          note: string
          owner_id: string
          updated_at?: string
        }
        Update: {
          area?: string | null
          created_at?: string
          gear_id?: string
          id?: string
          logged_on?: string
          note?: string
          owner_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "gear_wear_logs_gear_id_fkey"
            columns: ["gear_id"]
            isOneToOne: false
            referencedRelation: "gear"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gear_wear_logs_gear_id_fkey"
            columns: ["gear_id"]
            isOneToOne: false
            referencedRelation: "gear_with_distance"
            referencedColumns: ["id"]
          },
        ]
      }
      global_segment_efforts: {
        Row: {
          created_at: string
          global_segment_id: string
          id: string
          matched_by: string
          run_id: string
          server_matched_at: string | null
          started_at: string
          state: string
          state_reason: string | null
          time_seconds: number
          user_id: string
        }
        Insert: {
          created_at?: string
          global_segment_id: string
          id?: string
          matched_by?: string
          run_id: string
          server_matched_at?: string | null
          started_at: string
          state?: string
          state_reason?: string | null
          time_seconds: number
          user_id: string
        }
        Update: {
          created_at?: string
          global_segment_id?: string
          id?: string
          matched_by?: string
          run_id?: string
          server_matched_at?: string | null
          started_at?: string
          state?: string
          state_reason?: string | null
          time_seconds?: number
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "global_segment_efforts_global_segment_id_fkey"
            columns: ["global_segment_id"]
            isOneToOne: false
            referencedRelation: "global_segments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "global_segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "global_segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "global_segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "global_segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      global_segments: {
        Row: {
          country_code: string | null
          created_at: string
          created_by: string | null
          description: string | null
          distance_m: number
          elevation_m: number | null
          end_gate_bearing_deg: number | null
          end_gate_half_width_m: number | null
          end_gate_lat: number | null
          end_gate_lng: number | null
          end_gate_source: string | null
          id: string
          is_active: boolean
          name: string
          preview: Json | null
          region: string | null
          start_gate_bearing_deg: number | null
          start_gate_half_width_m: number | null
          start_gate_lat: number | null
          start_gate_lng: number | null
          start_gate_source: string | null
          surface: string
          waypoints: Json
        }
        Insert: {
          country_code?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          distance_m: number
          elevation_m?: number | null
          end_gate_bearing_deg?: number | null
          end_gate_half_width_m?: number | null
          end_gate_lat?: number | null
          end_gate_lng?: number | null
          end_gate_source?: string | null
          id?: string
          is_active?: boolean
          name: string
          preview?: Json | null
          region?: string | null
          start_gate_bearing_deg?: number | null
          start_gate_half_width_m?: number | null
          start_gate_lat?: number | null
          start_gate_lng?: number | null
          start_gate_source?: string | null
          surface?: string
          waypoints: Json
        }
        Update: {
          country_code?: string | null
          created_at?: string
          created_by?: string | null
          description?: string | null
          distance_m?: number
          elevation_m?: number | null
          end_gate_bearing_deg?: number | null
          end_gate_half_width_m?: number | null
          end_gate_lat?: number | null
          end_gate_lng?: number | null
          end_gate_source?: string | null
          id?: string
          is_active?: boolean
          name?: string
          preview?: Json | null
          region?: string | null
          start_gate_bearing_deg?: number | null
          start_gate_half_width_m?: number | null
          start_gate_lat?: number | null
          start_gate_lng?: number | null
          start_gate_source?: string | null
          surface?: string
          waypoints?: Json
        }
        Relationships: []
      }
      gym_routine_exercises: {
        Row: {
          exercise_key: string
          exercise_name: string
          id: string
          modality: string
          notes: string | null
          position: number
          progression: string
          progression_params: Json
          routine_id: string
          superset_group: number | null
          superset_order: number | null
        }
        Insert: {
          exercise_key?: string
          exercise_name: string
          id?: string
          modality?: string
          notes?: string | null
          position: number
          progression?: string
          progression_params?: Json
          routine_id: string
          superset_group?: number | null
          superset_order?: number | null
        }
        Update: {
          exercise_key?: string
          exercise_name?: string
          id?: string
          modality?: string
          notes?: string | null
          position?: number
          progression?: string
          progression_params?: Json
          routine_id?: string
          superset_group?: number | null
          superset_order?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "gym_routine_exercises_routine_id_fkey"
            columns: ["routine_id"]
            isOneToOne: false
            referencedRelation: "gym_routines"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gym_routine_exercises_routine_id_fkey"
            columns: ["routine_id"]
            isOneToOne: false
            referencedRelation: "public_gym_routines"
            referencedColumns: ["id"]
          },
        ]
      }
      gym_routine_sets: {
        Row: {
          id: string
          rest_s: number | null
          routine_exercise_id: string
          set_index: number
          set_type: string
          target_distance_m: number | null
          target_duration_s: number | null
          target_percent_1rm: number | null
          target_reps_max: number | null
          target_reps_min: number | null
          target_rpe: number | null
          target_weight_kg: number | null
          tempo: string | null
        }
        Insert: {
          id?: string
          rest_s?: number | null
          routine_exercise_id: string
          set_index: number
          set_type?: string
          target_distance_m?: number | null
          target_duration_s?: number | null
          target_percent_1rm?: number | null
          target_reps_max?: number | null
          target_reps_min?: number | null
          target_rpe?: number | null
          target_weight_kg?: number | null
          tempo?: string | null
        }
        Update: {
          id?: string
          rest_s?: number | null
          routine_exercise_id?: string
          set_index?: number
          set_type?: string
          target_distance_m?: number | null
          target_duration_s?: number | null
          target_percent_1rm?: number | null
          target_reps_max?: number | null
          target_reps_min?: number | null
          target_rpe?: number | null
          target_weight_kg?: number | null
          tempo?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "gym_routine_sets_routine_exercise_id_fkey"
            columns: ["routine_exercise_id"]
            isOneToOne: false
            referencedRelation: "gym_routine_exercises"
            referencedColumns: ["id"]
          },
        ]
      }
      gym_routines: {
        Row: {
          author_id: string
          club_id: string | null
          created_at: string
          exercise_count: number
          external_id: string | null
          id: string
          is_public_template: boolean
          last_modified_at: string
          notes: string | null
          periodisation: string
          title: string
        }
        Insert: {
          author_id: string
          club_id?: string | null
          created_at?: string
          exercise_count?: number
          external_id?: string | null
          id?: string
          is_public_template?: boolean
          last_modified_at?: string
          notes?: string | null
          periodisation?: string
          title: string
        }
        Update: {
          author_id?: string
          club_id?: string | null
          created_at?: string
          exercise_count?: number
          external_id?: string | null
          id?: string
          is_public_template?: boolean
          last_modified_at?: string
          notes?: string | null
          periodisation?: string
          title?: string
        }
        Relationships: [
          {
            foreignKeyName: "gym_routines_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gym_routines_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      gym_sets: {
        Row: {
          duration_s: number | null
          exercise_id: string | null
          exercise_key: string
          exercise_name: string
          id: string
          reps: number | null
          rpe: number | null
          set_index: number
          set_type: string
          weight_kg: number | null
          workout_id: string
        }
        Insert: {
          duration_s?: number | null
          exercise_id?: string | null
          exercise_key?: string
          exercise_name: string
          id?: string
          reps?: number | null
          rpe?: number | null
          set_index: number
          set_type?: string
          weight_kg?: number | null
          workout_id: string
        }
        Update: {
          duration_s?: number | null
          exercise_id?: string | null
          exercise_key?: string
          exercise_name?: string
          id?: string
          reps?: number | null
          rpe?: number | null
          set_index?: number
          set_type?: string
          weight_kg?: number | null
          workout_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "gym_sets_exercise_id_fkey"
            columns: ["exercise_id"]
            isOneToOne: false
            referencedRelation: "exercises"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gym_sets_workout_id_fkey"
            columns: ["workout_id"]
            isOneToOne: false
            referencedRelation: "gym_workouts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gym_sets_workout_id_fkey"
            columns: ["workout_id"]
            isOneToOne: false
            referencedRelation: "public_gym_workouts"
            referencedColumns: ["id"]
          },
        ]
      }
      gym_workouts: {
        Row: {
          created_at: string
          duration_s: number | null
          external_id: string | null
          id: string
          is_public: boolean
          last_modified_at: string
          metadata: Json
          notes: string | null
          set_count: number
          started_at: string
          title: string | null
          user_id: string
          volume_kg: number
        }
        Insert: {
          created_at?: string
          duration_s?: number | null
          external_id?: string | null
          id?: string
          is_public?: boolean
          last_modified_at?: string
          metadata?: Json
          notes?: string | null
          set_count?: number
          started_at?: string
          title?: string | null
          user_id: string
          volume_kg?: number
        }
        Update: {
          created_at?: string
          duration_s?: number | null
          external_id?: string | null
          id?: string
          is_public?: boolean
          last_modified_at?: string
          metadata?: Json
          notes?: string | null
          set_count?: number
          started_at?: string
          title?: string | null
          user_id?: string
          volume_kg?: number
        }
        Relationships: []
      }
      instructor_payout_accounts: {
        Row: {
          charges_enabled: boolean
          country: string | null
          created_at: string
          default_currency: string | null
          details_submitted: boolean
          onboarded_at: string | null
          payouts_enabled: boolean
          stripe_connect_account_id: string
          updated_at: string
          user_id: string
        }
        Insert: {
          charges_enabled?: boolean
          country?: string | null
          created_at?: string
          default_currency?: string | null
          details_submitted?: boolean
          onboarded_at?: string | null
          payouts_enabled?: boolean
          stripe_connect_account_id: string
          updated_at?: string
          user_id: string
        }
        Update: {
          charges_enabled?: boolean
          country?: string | null
          created_at?: string
          default_currency?: string | null
          details_submitted?: boolean
          onboarded_at?: string | null
          payouts_enabled?: boolean
          stripe_connect_account_id?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      integrations: {
        Row: {
          access_token_secret_id: string | null
          created_at: string | null
          disconnected_at: string | null
          disconnected_reason: string | null
          end_dismissed_for: string | null
          external_id: string | null
          id: string
          last_sync_at: string | null
          provider: string
          refresh_refused_at: string | null
          refresh_token_secret_id: string | null
          revoke_unconfirmed_at: string | null
          scope: string | null
          sync_cursor: string | null
          token_expiry: string | null
          updated_at: string | null
          user_id: string
        }
        Insert: {
          access_token_secret_id?: string | null
          created_at?: string | null
          disconnected_at?: string | null
          disconnected_reason?: string | null
          end_dismissed_for?: string | null
          external_id?: string | null
          id?: string
          last_sync_at?: string | null
          provider: string
          refresh_refused_at?: string | null
          refresh_token_secret_id?: string | null
          revoke_unconfirmed_at?: string | null
          scope?: string | null
          sync_cursor?: string | null
          token_expiry?: string | null
          updated_at?: string | null
          user_id: string
        }
        Update: {
          access_token_secret_id?: string | null
          created_at?: string | null
          disconnected_at?: string | null
          disconnected_reason?: string | null
          end_dismissed_for?: string | null
          external_id?: string | null
          id?: string
          last_sync_at?: string | null
          provider?: string
          refresh_refused_at?: string | null
          refresh_token_secret_id?: string | null
          revoke_unconfirmed_at?: string | null
          scope?: string | null
          sync_cursor?: string | null
          token_expiry?: string | null
          updated_at?: string | null
          user_id?: string
        }
        Relationships: []
      }
      jobs: {
        Row: {
          attempts: number
          created_at: string
          finished_at: string | null
          id: number
          kind: string
          lane: number
          last_error: string | null
          locked_at: string | null
          locked_by: string | null
          max_attempts: number
          owner: string | null
          payload: Json
          scheduled_at: string
          status: string
          updated_at: string
        }
        Insert: {
          attempts?: number
          created_at?: string
          finished_at?: string | null
          id?: never
          kind: string
          lane?: number
          last_error?: string | null
          locked_at?: string | null
          locked_by?: string | null
          max_attempts?: number
          owner?: string | null
          payload?: Json
          scheduled_at?: string
          status?: string
          updated_at?: string
        }
        Update: {
          attempts?: number
          created_at?: string
          finished_at?: string | null
          id?: never
          kind?: string
          lane?: number
          last_error?: string | null
          locked_at?: string | null
          locked_by?: string | null
          max_attempts?: number
          owner?: string | null
          payload?: Json
          scheduled_at?: string
          status?: string
          updated_at?: string
        }
        Relationships: []
      }
      lifecycle_email_log: {
        Row: {
          sent_at: string
          template: string
          user_id: string
        }
        Insert: {
          sent_at?: string
          template: string
          user_id: string
        }
        Update: {
          sent_at?: string
          template?: string
          user_id?: string
        }
        Relationships: []
      }
      live_run_pings: {
        Row: {
          at: string
          bpm: number | null
          coarse: boolean
          distance_m: number | null
          elapsed_s: number | null
          ele: number | null
          id: number
          lat: number
          lng: number
          run_id: string
          user_id: string
          weak_gps: boolean
        }
        Insert: {
          at?: string
          bpm?: number | null
          coarse?: boolean
          distance_m?: number | null
          elapsed_s?: number | null
          ele?: number | null
          id?: number
          lat: number
          lng: number
          run_id: string
          user_id: string
          weak_gps?: boolean
        }
        Update: {
          at?: string
          bpm?: number | null
          coarse?: boolean
          distance_m?: number | null
          elapsed_s?: number | null
          ele?: number | null
          id?: number
          lat?: number
          lng?: number
          run_id?: string
          user_id?: string
          weak_gps?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "live_run_pings_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_run_pings_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_run_pings_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "live_run_pings_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      mcp_tool_calls: {
        Row: {
          arg_keys: string[]
          client_id: string
          created_at: string
          id: string
          outcome: string
          tool: string
          user_id: string
        }
        Insert: {
          arg_keys?: string[]
          client_id: string
          created_at?: string
          id?: string
          outcome: string
          tool: string
          user_id: string
        }
        Update: {
          arg_keys?: string[]
          client_id?: string
          created_at?: string
          id?: string
          outcome?: string
          tool?: string
          user_id?: string
        }
        Relationships: []
      }
      meal_template_items: {
        Row: {
          calories: number | null
          carbs_g: number | null
          external_id: string | null
          fat_g: number | null
          id: string
          item_name: string
          meal_slot: string | null
          position: number
          protein_g: number | null
          template_id: string
        }
        Insert: {
          calories?: number | null
          carbs_g?: number | null
          external_id?: string | null
          fat_g?: number | null
          id?: string
          item_name: string
          meal_slot?: string | null
          position: number
          protein_g?: number | null
          template_id: string
        }
        Update: {
          calories?: number | null
          carbs_g?: number | null
          external_id?: string | null
          fat_g?: number | null
          id?: string
          item_name?: string
          meal_slot?: string | null
          position?: number
          protein_g?: number | null
          template_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "meal_template_items_template_id_fkey"
            columns: ["template_id"]
            isOneToOne: false
            referencedRelation: "meal_templates"
            referencedColumns: ["id"]
          },
        ]
      }
      meal_templates: {
        Row: {
          created_at: string
          external_id: string | null
          id: string
          item_count: number
          last_modified_at: string
          meal_slot: string | null
          name: string
          user_id: string
        }
        Insert: {
          created_at?: string
          external_id?: string | null
          id?: string
          item_count?: number
          last_modified_at?: string
          meal_slot?: string | null
          name: string
          user_id: string
        }
        Update: {
          created_at?: string
          external_id?: string | null
          id?: string
          item_count?: number
          last_modified_at?: string
          meal_slot?: string | null
          name?: string
          user_id?: string
        }
        Relationships: []
      }
      monthly_funding: {
        Row: {
          amount_received: number
          donor_count: number
          month: string
          updated_at: string
        }
        Insert: {
          amount_received?: number
          donor_count?: number
          month: string
          updated_at?: string
        }
        Update: {
          amount_received?: number
          donor_count?: number
          month?: string
          updated_at?: string
        }
        Relationships: []
      }
      notifications: {
        Row: {
          achievement_id: string | null
          activity_id: string | null
          activity_kind: string | null
          actor_id: string | null
          challenge_id: string | null
          club_id: string | null
          comment_id: string | null
          conversation_id: string | null
          course_alert_id: string | null
          created_at: string
          email_sent_at: string | null
          event_id: string | null
          event_instance_start: string | null
          event_title: string | null
          export_format: string | null
          id: string
          kind: string
          native_push_sent_at: string | null
          park_course_id: string | null
          park_course_month: string | null
          park_course_time_s: number | null
          plan_id: string | null
          read_at: string | null
          refunded: boolean
          run_id: string | null
          user_id: string
          web_push_sent_at: string | null
        }
        Insert: {
          achievement_id?: string | null
          activity_id?: string | null
          activity_kind?: string | null
          actor_id?: string | null
          challenge_id?: string | null
          club_id?: string | null
          comment_id?: string | null
          conversation_id?: string | null
          course_alert_id?: string | null
          created_at?: string
          email_sent_at?: string | null
          event_id?: string | null
          event_instance_start?: string | null
          event_title?: string | null
          export_format?: string | null
          id?: string
          kind: string
          native_push_sent_at?: string | null
          park_course_id?: string | null
          park_course_month?: string | null
          park_course_time_s?: number | null
          plan_id?: string | null
          read_at?: string | null
          refunded?: boolean
          run_id?: string | null
          user_id: string
          web_push_sent_at?: string | null
        }
        Update: {
          achievement_id?: string | null
          activity_id?: string | null
          activity_kind?: string | null
          actor_id?: string | null
          challenge_id?: string | null
          club_id?: string | null
          comment_id?: string | null
          conversation_id?: string | null
          course_alert_id?: string | null
          created_at?: string
          email_sent_at?: string | null
          event_id?: string | null
          event_instance_start?: string | null
          event_title?: string | null
          export_format?: string | null
          id?: string
          kind?: string
          native_push_sent_at?: string | null
          park_course_id?: string | null
          park_course_month?: string | null
          park_course_time_s?: number | null
          plan_id?: string | null
          read_at?: string | null
          refunded?: boolean
          run_id?: string | null
          user_id?: string
          web_push_sent_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "notifications_achievement_id_fkey"
            columns: ["achievement_id"]
            isOneToOne: false
            referencedRelation: "achievements"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_challenge_id_fkey"
            columns: ["challenge_id"]
            isOneToOne: false
            referencedRelation: "challenges"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "notifications_comment_id_fkey"
            columns: ["comment_id"]
            isOneToOne: false
            referencedRelation: "run_comments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_conversation_id_fkey"
            columns: ["conversation_id"]
            isOneToOne: false
            referencedRelation: "conversations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_course_alert_id_fkey"
            columns: ["course_alert_id"]
            isOneToOne: false
            referencedRelation: "course_alerts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "notifications_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      nutrition_plan_assignments: {
        Row: {
          assigned_by: string | null
          client_id: string
          created_at: string
          end_date: string | null
          id: string
          last_modified_at: string
          plan_id: string
          start_date: string
          status: string
        }
        Insert: {
          assigned_by?: string | null
          client_id: string
          created_at?: string
          end_date?: string | null
          id?: string
          last_modified_at?: string
          plan_id: string
          start_date: string
          status?: string
        }
        Update: {
          assigned_by?: string | null
          client_id?: string
          created_at?: string
          end_date?: string | null
          id?: string
          last_modified_at?: string
          plan_id?: string
          start_date?: string
          status?: string
        }
        Relationships: [
          {
            foreignKeyName: "nutrition_plan_assignments_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "nutrition_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      nutrition_plans: {
        Row: {
          author_id: string
          created_at: string
          external_id: string | null
          goal_phase: string
          id: string
          last_modified_at: string
          notes: string | null
          progression: string
          progression_params: Json
          target_calories: number
          target_carbs_g: number | null
          target_fat_g: number | null
          target_protein_g: number | null
          title: string
          training_calories: number | null
          training_carbs_g: number | null
        }
        Insert: {
          author_id: string
          created_at?: string
          external_id?: string | null
          goal_phase?: string
          id?: string
          last_modified_at?: string
          notes?: string | null
          progression?: string
          progression_params?: Json
          target_calories: number
          target_carbs_g?: number | null
          target_fat_g?: number | null
          target_protein_g?: number | null
          title: string
          training_calories?: number | null
          training_carbs_g?: number | null
        }
        Update: {
          author_id?: string
          created_at?: string
          external_id?: string | null
          goal_phase?: string
          id?: string
          last_modified_at?: string
          notes?: string | null
          progression?: string
          progression_params?: Json
          target_calories?: number
          target_carbs_g?: number | null
          target_fat_g?: number | null
          target_protein_g?: number | null
          title?: string
          training_calories?: number | null
          training_carbs_g?: number | null
        }
        Relationships: []
      }
      organiser_dispute_actions: {
        Row: {
          action: string
          actor_id: string | null
          created_at: string
          deadline_at: string | null
          id: number
          note: string | null
          organiser_club_id: string | null
          organiser_club_name: string
          source_plan_id: string | null
          target_id: string
          target_kind: string
          target_owner_id: string | null
        }
        Insert: {
          action: string
          actor_id?: string | null
          created_at?: string
          deadline_at?: string | null
          id?: never
          note?: string | null
          organiser_club_id?: string | null
          organiser_club_name: string
          source_plan_id?: string | null
          target_id: string
          target_kind: string
          target_owner_id?: string | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          created_at?: string
          deadline_at?: string | null
          id?: never
          note?: string | null
          organiser_club_id?: string | null
          organiser_club_name?: string
          source_plan_id?: string | null
          target_id?: string
          target_kind?: string
          target_owner_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "organiser_dispute_actions_organiser_club_id_fkey"
            columns: ["organiser_club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "organiser_dispute_actions_organiser_club_id_fkey"
            columns: ["organiser_club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      park_collections: {
        Row: {
          created_at: string
          description: string | null
          id: string
          is_active: boolean
          max_course_distance_m: number | null
          min_course_distance_m: number | null
          rule_agencies: string[] | null
          rule_designations: string[] | null
          rule_kinds: string[] | null
          rule_park_slugs: string[] | null
          rule_region_codes: string[] | null
          slug: string
          sort_order: number
          title: string
          updated_at: string
        }
        Insert: {
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          max_course_distance_m?: number | null
          min_course_distance_m?: number | null
          rule_agencies?: string[] | null
          rule_designations?: string[] | null
          rule_kinds?: string[] | null
          rule_park_slugs?: string[] | null
          rule_region_codes?: string[] | null
          slug: string
          sort_order?: number
          title: string
          updated_at?: string
        }
        Update: {
          created_at?: string
          description?: string | null
          id?: string
          is_active?: boolean
          max_course_distance_m?: number | null
          min_course_distance_m?: number | null
          rule_agencies?: string[] | null
          rule_designations?: string[] | null
          rule_kinds?: string[] | null
          rule_park_slugs?: string[] | null
          rule_region_codes?: string[] | null
          slug?: string
          sort_order?: number
          title?: string
          updated_at?: string
        }
        Relationships: []
      }
      park_course_alert_closures: {
        Row: {
          close_action_id: number
          created_at: string
          flag_id: number
          id: number
          park_course_id: string
          ready_at: string | null
          ready_reason: string | null
          reopen_action_id: number | null
          reopens_on: string | null
        }
        Insert: {
          close_action_id: number
          created_at?: string
          flag_id: number
          id?: never
          park_course_id: string
          ready_at?: string | null
          ready_reason?: string | null
          reopen_action_id?: number | null
          reopens_on?: string | null
        }
        Update: {
          close_action_id?: number
          created_at?: string
          flag_id?: number
          id?: never
          park_course_id?: string
          ready_at?: string | null
          ready_reason?: string | null
          reopen_action_id?: number | null
          reopens_on?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "park_course_alert_closures_close_action_id_fkey"
            columns: ["close_action_id"]
            isOneToOne: true
            referencedRelation: "park_course_status_actions"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_alert_closures_flag_id_fkey"
            columns: ["flag_id"]
            isOneToOne: false
            referencedRelation: "park_course_nps_alerts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_alert_closures_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_alert_closures_reopen_action_id_fkey"
            columns: ["reopen_action_id"]
            isOneToOne: false
            referencedRelation: "park_course_status_actions"
            referencedColumns: ["id"]
          },
        ]
      }
      park_course_attempts: {
        Row: {
          checkpoint_count: number
          course_m: number
          created_at: string
          id: string
          matcher_version: number
          missed_checkpoint: number | null
          outcome: string
          park_course_id: string
          progress_m: number
          run_id: string
          user_id: string
        }
        Insert: {
          checkpoint_count: number
          course_m: number
          created_at?: string
          id?: string
          matcher_version: number
          missed_checkpoint?: number | null
          outcome: string
          park_course_id: string
          progress_m: number
          run_id: string
          user_id: string
        }
        Update: {
          checkpoint_count?: number
          course_m?: number
          created_at?: string
          id?: string
          matcher_version?: number
          missed_checkpoint?: number | null
          outcome?: string
          park_course_id?: string
          progress_m?: number
          run_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "park_course_attempts_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_attempts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_attempts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_attempts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_attempts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      park_course_claims: {
        Row: {
          claimed_at: string | null
          park_course_id: string
          run_id: string
          user_id: string
        }
        Insert: {
          claimed_at?: string | null
          park_course_id: string
          run_id: string
          user_id: string
        }
        Update: {
          claimed_at?: string | null
          park_course_id?: string
          run_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "park_course_claims_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_claims_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_claims_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_claims_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_course_claims_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      park_course_line_surveys: {
        Row: {
          iqr_m: number
          line_version: string
          matcher_version: number
          median_offset_m: number
          park_course_id: string
          runners: number
          station_m: number
          surveyed_at: string
        }
        Insert: {
          iqr_m: number
          line_version: string
          matcher_version: number
          median_offset_m: number
          park_course_id: string
          runners: number
          station_m: number
          surveyed_at?: string
        }
        Update: {
          iqr_m?: number
          line_version?: string
          matcher_version?: number
          median_offset_m?: number
          park_course_id?: string
          runners?: number
          station_m?: number
          surveyed_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "park_course_line_surveys_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
        ]
      }
      park_course_nps_alerts: {
        Row: {
          alert_id: string
          category: string
          close_ready_at: string | null
          description: string
          first_seen_at: string
          gone_at: string | null
          id: number
          last_seen_at: string
          match: string
          matched_text: string | null
          matched_trail: string | null
          missing_reads: number
          missing_since: string | null
          park_course_id: string
          review_status: string
          reviewed_at: string | null
          reviewed_by: string | null
          title: string
          url: string | null
        }
        Insert: {
          alert_id: string
          category: string
          close_ready_at?: string | null
          description?: string
          first_seen_at?: string
          gone_at?: string | null
          id?: never
          last_seen_at?: string
          match: string
          matched_text?: string | null
          matched_trail?: string | null
          missing_reads?: number
          missing_since?: string | null
          park_course_id: string
          review_status?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          title: string
          url?: string | null
        }
        Update: {
          alert_id?: string
          category?: string
          close_ready_at?: string | null
          description?: string
          first_seen_at?: string
          gone_at?: string | null
          id?: never
          last_seen_at?: string
          match?: string
          matched_text?: string | null
          matched_trail?: string | null
          missing_reads?: number
          missing_since?: string | null
          park_course_id?: string
          review_status?: string
          reviewed_at?: string | null
          reviewed_by?: string | null
          title?: string
          url?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "park_course_nps_alerts_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
        ]
      }
      park_course_status_actions: {
        Row: {
          action: string
          actor_id: string | null
          course_slug: string
          created_at: string
          id: number
          note: string | null
          park_course_id: string | null
          reports_resolved: number
          status_before: string
        }
        Insert: {
          action: string
          actor_id?: string | null
          course_slug: string
          created_at?: string
          id?: never
          note?: string | null
          park_course_id?: string | null
          reports_resolved?: number
          status_before: string
        }
        Update: {
          action?: string
          actor_id?: string | null
          course_slug?: string
          created_at?: string
          id?: never
          note?: string | null
          park_course_id?: string | null
          reports_resolved?: number
          status_before?: string
        }
        Relationships: [
          {
            foreignKeyName: "park_course_status_actions_park_course_id_fkey"
            columns: ["park_course_id"]
            isOneToOne: false
            referencedRelation: "park_courses"
            referencedColumns: ["id"]
          },
        ]
      }
      park_courses: {
        Row: {
          attribution: string | null
          checkpoints: Json
          course_shape: string
          created_at: string
          difficulty: string | null
          geometry_source: string
          global_segment_id: string
          id: string
          laps: number | null
          park_id: string
          route_guide: Json | null
          route_guide_checked_at: string | null
          route_id: string | null
          season_open_ended: boolean
          season_reopens_on: string | null
          seasonal_closures: Json
          shared_use: string | null
          short_name: string | null
          slug: string
          source_checked_at: string | null
          source_ref: string | null
          status: string
          status_checked_at: string | null
          status_note: string | null
          trail_names: string[]
          walk_in: Json | null
        }
        Insert: {
          attribution?: string | null
          checkpoints?: Json
          course_shape: string
          created_at?: string
          difficulty?: string | null
          geometry_source: string
          global_segment_id: string
          id?: string
          laps?: number | null
          park_id: string
          route_guide?: Json | null
          route_guide_checked_at?: string | null
          route_id?: string | null
          season_open_ended?: boolean
          season_reopens_on?: string | null
          seasonal_closures?: Json
          shared_use?: string | null
          short_name?: string | null
          slug: string
          source_checked_at?: string | null
          source_ref?: string | null
          status?: string
          status_checked_at?: string | null
          status_note?: string | null
          trail_names?: string[]
          walk_in?: Json | null
        }
        Update: {
          attribution?: string | null
          checkpoints?: Json
          course_shape?: string
          created_at?: string
          difficulty?: string | null
          geometry_source?: string
          global_segment_id?: string
          id?: string
          laps?: number | null
          park_id?: string
          route_guide?: Json | null
          route_guide_checked_at?: string | null
          route_id?: string | null
          season_open_ended?: boolean
          season_reopens_on?: string | null
          seasonal_closures?: Json
          shared_use?: string | null
          short_name?: string | null
          slug?: string
          source_checked_at?: string | null
          source_ref?: string | null
          status?: string
          status_checked_at?: string | null
          status_note?: string | null
          trail_names?: string[]
          walk_in?: Json | null
        }
        Relationships: [
          {
            foreignKeyName: "park_courses_global_segment_id_fkey"
            columns: ["global_segment_id"]
            isOneToOne: true
            referencedRelation: "global_segments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_courses_park_id_fkey"
            columns: ["park_id"]
            isOneToOne: false
            referencedRelation: "parks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "park_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "park_courses_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      parks: {
        Row: {
          agency: string
          bbox_max_lat: number | null
          bbox_max_lng: number | null
          bbox_min_lat: number | null
          bbox_min_lng: number | null
          centroid_lat: number | null
          centroid_lng: number | null
          country_code: string
          created_at: string
          description: string | null
          designation: string | null
          id: string
          is_active: boolean
          kind: string
          name: string
          nps_park_code: string | null
          region_code: string
          slug: string
          timezone: string
          unit_name: string | null
          website_url: string | null
        }
        Insert: {
          agency: string
          bbox_max_lat?: number | null
          bbox_max_lng?: number | null
          bbox_min_lat?: number | null
          bbox_min_lng?: number | null
          centroid_lat?: number | null
          centroid_lng?: number | null
          country_code: string
          created_at?: string
          description?: string | null
          designation?: string | null
          id?: string
          is_active?: boolean
          kind?: string
          name: string
          nps_park_code?: string | null
          region_code: string
          slug: string
          timezone: string
          unit_name?: string | null
          website_url?: string | null
        }
        Update: {
          agency?: string
          bbox_max_lat?: number | null
          bbox_max_lng?: number | null
          bbox_min_lat?: number | null
          bbox_min_lng?: number | null
          centroid_lat?: number | null
          centroid_lng?: number | null
          country_code?: string
          created_at?: string
          description?: string | null
          designation?: string | null
          id?: string
          is_active?: boolean
          kind?: string
          name?: string
          nps_park_code?: string | null
          region_code?: string
          slug?: string
          timezone?: string
          unit_name?: string | null
          website_url?: string | null
        }
        Relationships: []
      }
      payment_problem_settlements: {
        Row: {
          note: string
          problem_id: string
          reason: string
          settled_at: string
        }
        Insert: {
          note: string
          problem_id: string
          reason: string
          settled_at?: string
        }
        Update: {
          note?: string
          problem_id?: string
          reason?: string
          settled_at?: string
        }
        Relationships: []
      }
      payment_refunds: {
        Row: {
          amount_cents: number
          created_at: string
          donation_id: string | null
          event_order_id: string | null
          failed_at: string | null
          failure_reason: string | null
          id: string
          status: string
          stripe_refund_id: string
          updated_at: string
        }
        Insert: {
          amount_cents: number
          created_at?: string
          donation_id?: string | null
          event_order_id?: string | null
          failed_at?: string | null
          failure_reason?: string | null
          id?: string
          status: string
          stripe_refund_id: string
          updated_at?: string
        }
        Update: {
          amount_cents?: number
          created_at?: string
          donation_id?: string | null
          event_order_id?: string | null
          failed_at?: string | null
          failure_reason?: string | null
          id?: string
          status?: string
          stripe_refund_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "payment_refunds_donation_id_fkey"
            columns: ["donation_id"]
            isOneToOne: false
            referencedRelation: "donations"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "payment_refunds_event_order_id_fkey"
            columns: ["event_order_id"]
            isOneToOne: false
            referencedRelation: "event_orders"
            referencedColumns: ["id"]
          },
        ]
      }
      personal_record_improvements: {
        Row: {
          achieved_at: string
          best_time_s: number
          created_at: string
          distance: string
          id: string
          previous_time_s: number | null
          run_id: string
          user_id: string
        }
        Insert: {
          achieved_at: string
          best_time_s: number
          created_at?: string
          distance: string
          id?: string
          previous_time_s?: number | null
          run_id: string
          user_id: string
        }
        Update: {
          achieved_at?: string
          best_time_s?: number
          created_at?: string
          distance?: string
          id?: string
          previous_time_s?: number | null
          run_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "personal_record_improvements_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "personal_record_improvements_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "personal_record_improvements_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "personal_record_improvements_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      personal_records: {
        Row: {
          achieved_at: string
          best_time_s: number
          distance: string
          run_id: string | null
          updated_at: string
          user_id: string
        }
        Insert: {
          achieved_at: string
          best_time_s: number
          distance: string
          run_id?: string | null
          updated_at?: string
          user_id: string
        }
        Update: {
          achieved_at?: string
          best_time_s?: number
          distance?: string
          run_id?: string | null
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "personal_records_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "personal_records_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "personal_records_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "personal_records_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_adjustments: {
        Row: {
          changes: Json
          created_at: string
          id: string
          occurrence_key: string
          plan_id: string
          restored_count: number | null
          reverted_at: string | null
          trigger: string
          user_id: string
          week_index: number
        }
        Insert: {
          changes: Json
          created_at?: string
          id?: string
          occurrence_key: string
          plan_id: string
          restored_count?: number | null
          reverted_at?: string | null
          trigger: string
          user_id: string
          week_index: number
        }
        Update: {
          changes?: Json
          created_at?: string
          id?: string
          occurrence_key?: string
          plan_id?: string
          restored_count?: number | null
          reverted_at?: string | null
          trigger?: string
          user_id?: string
          week_index?: number
        }
        Relationships: [
          {
            foreignKeyName: "plan_adjustments_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_calendar_feeds: {
        Row: {
          created_at: string
          id: string
          last_fetched_at: string | null
          secret_hash: string
          user_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          last_fetched_at?: string | null
          secret_hash: string
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          last_fetched_at?: string | null
          secret_hash?: string
          user_id?: string
        }
        Relationships: []
      }
      plan_change_drafts: {
        Row: {
          changes: Json
          client_id: string | null
          created_at: string
          decided_at: string | null
          expires_at: string
          fingerprint: string
          goal: Json | null
          id: string
          operations: Json
          plan_id: string
          reasons: Json
          status: string
          user_id: string
          verdict: string
        }
        Insert: {
          changes: Json
          client_id?: string | null
          created_at?: string
          decided_at?: string | null
          expires_at?: string
          fingerprint: string
          goal?: Json | null
          id?: string
          operations: Json
          plan_id: string
          reasons?: Json
          status?: string
          user_id: string
          verdict: string
        }
        Update: {
          changes?: Json
          client_id?: string | null
          created_at?: string
          decided_at?: string | null
          expires_at?: string
          fingerprint?: string
          goal?: Json | null
          id?: string
          operations?: Json
          plan_id?: string
          reasons?: Json
          status?: string
          user_id?: string
          verdict?: string
        }
        Relationships: [
          {
            foreignKeyName: "plan_change_drafts_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_change_requests: {
        Row: {
          athlete_id: string
          coach_id: string
          coach_note: string | null
          created_at: string
          decided_at: string | null
          edited_by_coach: boolean
          id: string
          include_following: boolean
          plan_id: string
          race: Json | null
          status: string
          weeks: Json
          workouts: Json
        }
        Insert: {
          athlete_id: string
          coach_id: string
          coach_note?: string | null
          created_at?: string
          decided_at?: string | null
          edited_by_coach?: boolean
          id?: string
          include_following?: boolean
          plan_id: string
          race?: Json | null
          status?: string
          weeks?: Json
          workouts?: Json
        }
        Update: {
          athlete_id?: string
          coach_id?: string
          coach_note?: string | null
          created_at?: string
          decided_at?: string | null
          edited_by_coach?: boolean
          id?: string
          include_following?: boolean
          plan_id?: string
          race?: Json | null
          status?: string
          weeks?: Json
          workouts?: Json
        }
        Relationships: [
          {
            foreignKeyName: "plan_change_requests_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_changes: {
        Row: {
          changes: Json
          client_id: string | null
          client_name: string | null
          created_at: string
          goal: Json | null
          id: string
          plan_id: string
          reasons: Json
          undone_at: string | null
          user_id: string
          verdict: string
        }
        Insert: {
          changes: Json
          client_id?: string | null
          client_name?: string | null
          created_at?: string
          goal?: Json | null
          id: string
          plan_id: string
          reasons?: Json
          undone_at?: string | null
          user_id: string
          verdict: string
        }
        Update: {
          changes?: Json
          client_id?: string | null
          client_name?: string | null
          created_at?: string
          goal?: Json | null
          id?: string
          plan_id?: string
          reasons?: Json
          undone_at?: string | null
          user_id?: string
          verdict?: string
        }
        Relationships: [
          {
            foreignKeyName: "plan_changes_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_weeks: {
        Row: {
          advice: string | null
          id: string
          notes: string | null
          phase: Database["public"]["Enums"]["plan_phase"]
          plan_id: string
          target_volume_m: number | null
          week_index: number
        }
        Insert: {
          advice?: string | null
          id?: string
          notes?: string | null
          phase?: Database["public"]["Enums"]["plan_phase"]
          plan_id: string
          target_volume_m?: number | null
          week_index: number
        }
        Update: {
          advice?: string | null
          id?: string
          notes?: string | null
          phase?: Database["public"]["Enums"]["plan_phase"]
          plan_id?: string
          target_volume_m?: number | null
          week_index?: number
        }
        Relationships: [
          {
            foreignKeyName: "plan_weeks_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      plan_workouts: {
        Row: {
          advice: string | null
          completed_at: string | null
          completed_run_id: string | null
          id: string
          kind: Database["public"]["Enums"]["workout_kind"]
          lengthened_from_m: number | null
          manually_completed: boolean
          missed_ack_at: string | null
          notes: string | null
          pace_zone: string | null
          race_name: string | null
          race_priority: string | null
          race_taper_applied_at: string | null
          scheduled_date: string
          skipped_at: string | null
          structure: Json | null
          target_distance_m: number | null
          target_duration_seconds: number | null
          target_hr_max_bpm: number | null
          target_hr_min_bpm: number | null
          target_pace_end_sec_per_km: number | null
          target_pace_sec_per_km: number | null
          target_pace_tolerance_sec: number | null
          target_rpe_max: number | null
          target_rpe_min: number | null
          updated_at: string | null
          updated_by: string | null
          week_id: string
        }
        Insert: {
          advice?: string | null
          completed_at?: string | null
          completed_run_id?: string | null
          id?: string
          kind: Database["public"]["Enums"]["workout_kind"]
          lengthened_from_m?: number | null
          manually_completed?: boolean
          missed_ack_at?: string | null
          notes?: string | null
          pace_zone?: string | null
          race_name?: string | null
          race_priority?: string | null
          race_taper_applied_at?: string | null
          scheduled_date: string
          skipped_at?: string | null
          structure?: Json | null
          target_distance_m?: number | null
          target_duration_seconds?: number | null
          target_hr_max_bpm?: number | null
          target_hr_min_bpm?: number | null
          target_pace_end_sec_per_km?: number | null
          target_pace_sec_per_km?: number | null
          target_pace_tolerance_sec?: number | null
          target_rpe_max?: number | null
          target_rpe_min?: number | null
          updated_at?: string | null
          updated_by?: string | null
          week_id: string
        }
        Update: {
          advice?: string | null
          completed_at?: string | null
          completed_run_id?: string | null
          id?: string
          kind?: Database["public"]["Enums"]["workout_kind"]
          lengthened_from_m?: number | null
          manually_completed?: boolean
          missed_ack_at?: string | null
          notes?: string | null
          pace_zone?: string | null
          race_name?: string | null
          race_priority?: string | null
          race_taper_applied_at?: string | null
          scheduled_date?: string
          skipped_at?: string | null
          structure?: Json | null
          target_distance_m?: number | null
          target_duration_seconds?: number | null
          target_hr_max_bpm?: number | null
          target_hr_min_bpm?: number | null
          target_pace_end_sec_per_km?: number | null
          target_pace_sec_per_km?: number | null
          target_pace_tolerance_sec?: number | null
          target_rpe_max?: number | null
          target_rpe_min?: number | null
          updated_at?: string | null
          updated_by?: string | null
          week_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "plan_workouts_completed_run_id_fkey"
            columns: ["completed_run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_workouts_completed_run_id_fkey"
            columns: ["completed_run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_workouts_completed_run_id_fkey"
            columns: ["completed_run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_workouts_completed_run_id_fkey"
            columns: ["completed_run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "plan_workouts_week_id_fkey"
            columns: ["week_id"]
            isOneToOne: false
            referencedRelation: "plan_weeks"
            referencedColumns: ["id"]
          },
        ]
      }
      platform_fees: {
        Row: {
          donation_fee_bps: number
          event_fee_bps: number
          id: boolean
          updated_at: string
        }
        Insert: {
          donation_fee_bps: number
          event_fee_bps: number
          id?: boolean
          updated_at?: string
        }
        Update: {
          donation_fee_bps?: number
          event_fee_bps?: number
          id?: boolean
          updated_at?: string
        }
        Relationships: []
      }
      public_recaps: {
        Row: {
          created_at: string
          id: string
          period_key: string
          period_kind: string
          snapshot: Json
          user_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          period_key: string
          period_kind: string
          snapshot: Json
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          period_key?: string
          period_kind?: string
          snapshot?: Json
          user_id?: string
        }
        Relationships: []
      }
      race_course_suggestions: {
        Row: {
          created_at: string
          id: string
          listing_id: string
          note: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          route_id: string
          status: string
          user_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          listing_id: string
          note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          route_id: string
          status?: string
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          listing_id?: string
          note?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          route_id?: string
          status?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "race_course_suggestions_listing_id_fkey"
            columns: ["listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_course_suggestions_listing_id_fkey"
            columns: ["listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_course_suggestions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "race_course_suggestions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_course_suggestions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_course_suggestions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      race_listing_audit: {
        Row: {
          action: string
          actor_id: string | null
          club_id: string | null
          created_at: string
          id: number
          listing_id: string
          route_id: string | null
        }
        Insert: {
          action: string
          actor_id?: string | null
          club_id?: string | null
          created_at?: string
          id?: never
          listing_id: string
          route_id?: string | null
        }
        Update: {
          action?: string
          actor_id?: string | null
          club_id?: string | null
          created_at?: string
          id?: never
          listing_id?: string
          route_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "race_listing_audit_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_listing_audit_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "race_listing_audit_listing_id_fkey"
            columns: ["listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_listing_audit_listing_id_fkey"
            columns: ["listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
        ]
      }
      race_listings: {
        Row: {
          course_checked_at: string | null
          course_source: string | null
          course_updated_at: string | null
          created_at: string
          distance_m: number | null
          entry_url: string | null
          id: string
          is_verified: boolean
          location_label: string | null
          location_point: unknown
          name: string
          organiser_club_id: string | null
          provider: string
          provider_race_id: string | null
          race_date: string
          results_url: string | null
          route_id: string | null
          submitted_by: string | null
          updated_at: string
        }
        Insert: {
          course_checked_at?: string | null
          course_source?: string | null
          course_updated_at?: string | null
          created_at?: string
          distance_m?: number | null
          entry_url?: string | null
          id?: string
          is_verified?: boolean
          location_label?: string | null
          location_point?: unknown
          name: string
          organiser_club_id?: string | null
          provider: string
          provider_race_id?: string | null
          race_date: string
          results_url?: string | null
          route_id?: string | null
          submitted_by?: string | null
          updated_at?: string
        }
        Update: {
          course_checked_at?: string | null
          course_source?: string | null
          course_updated_at?: string | null
          created_at?: string
          distance_m?: number | null
          entry_url?: string | null
          id?: string
          is_verified?: boolean
          location_label?: string | null
          location_point?: unknown
          name?: string
          organiser_club_id?: string | null
          provider?: string
          provider_race_id?: string | null
          race_date?: string
          results_url?: string | null
          route_id?: string | null
          submitted_by?: string | null
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "race_listings_organiser_club_id_fkey"
            columns: ["organiser_club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_listings_organiser_club_id_fkey"
            columns: ["organiser_club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "race_listings_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "race_listings_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_listings_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_listings_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      race_pings: {
        Row: {
          at: string
          bpm: number | null
          coarse: boolean
          distance_m: number | null
          elapsed_s: number | null
          event_id: string
          id: number
          instance_start: string
          lat: number
          lng: number
          received_at: string | null
          since_start_line_s: number | null
          user_id: string
        }
        Insert: {
          at?: string
          bpm?: number | null
          coarse?: boolean
          distance_m?: number | null
          elapsed_s?: number | null
          event_id: string
          id?: number
          instance_start: string
          lat: number
          lng: number
          received_at?: string | null
          since_start_line_s?: number | null
          user_id: string
        }
        Update: {
          at?: string
          bpm?: number | null
          coarse?: boolean
          distance_m?: number | null
          elapsed_s?: number | null
          event_id?: string
          id?: number
          instance_start?: string
          lat?: number
          lng?: number
          received_at?: string | null
          since_start_line_s?: number | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "race_pings_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      race_session_courses: {
        Row: {
          course_id: string
          distance_m: number | null
          event_id: string
          finish_gate_bearing_deg: number | null
          finish_gate_half_width_m: number | null
          finish_gate_lat: number | null
          finish_gate_lng: number | null
          finish_lap_count: number | null
          finish_lat: number | null
          finish_line_self_cross: boolean
          finish_lng: number | null
          frozen_at: string
          instance_start: string
          start_gate_bearing_deg: number | null
          start_gate_half_width_m: number | null
          start_gate_lat: number | null
          start_gate_lng: number | null
        }
        Insert: {
          course_id: string
          distance_m?: number | null
          event_id: string
          finish_gate_bearing_deg?: number | null
          finish_gate_half_width_m?: number | null
          finish_gate_lat?: number | null
          finish_gate_lng?: number | null
          finish_lap_count?: number | null
          finish_lat?: number | null
          finish_line_self_cross?: boolean
          finish_lng?: number | null
          frozen_at?: string
          instance_start: string
          start_gate_bearing_deg?: number | null
          start_gate_half_width_m?: number | null
          start_gate_lat?: number | null
          start_gate_lng?: number | null
        }
        Update: {
          course_id?: string
          distance_m?: number | null
          event_id?: string
          finish_gate_bearing_deg?: number | null
          finish_gate_half_width_m?: number | null
          finish_gate_lat?: number | null
          finish_gate_lng?: number | null
          finish_lap_count?: number | null
          finish_lat?: number | null
          finish_line_self_cross?: boolean
          finish_lng?: number | null
          frozen_at?: string
          instance_start?: string
          start_gate_bearing_deg?: number | null
          start_gate_half_width_m?: number | null
          start_gate_lat?: number | null
          start_gate_lng?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "race_session_courses_course_id_fkey"
            columns: ["course_id"]
            isOneToOne: false
            referencedRelation: "event_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "race_session_courses_session_fkey"
            columns: ["event_id", "instance_start"]
            isOneToOne: false
            referencedRelation: "race_sessions"
            referencedColumns: ["event_id", "instance_start"]
          },
          {
            foreignKeyName: "race_session_courses_session_fkey"
            columns: ["event_id", "instance_start"]
            isOneToOne: false
            referencedRelation: "race_sessions_redacted"
            referencedColumns: ["event_id", "instance_start"]
          },
        ]
      }
      race_sessions: {
        Row: {
          courses_frozen_at: string | null
          created_at: string
          event_id: string
          finished_at: string | null
          instance_start: string
          is_auto_approve: boolean
          scheduled_start_at: string | null
          start_mode: string
          started_at: string | null
          started_by: string | null
          status: string
          updated_at: string
          window_closes_at: string | null
          window_opens_at: string | null
        }
        Insert: {
          courses_frozen_at?: string | null
          created_at?: string
          event_id: string
          finished_at?: string | null
          instance_start: string
          is_auto_approve?: boolean
          scheduled_start_at?: string | null
          start_mode?: string
          started_at?: string | null
          started_by?: string | null
          status?: string
          updated_at?: string
          window_closes_at?: string | null
          window_opens_at?: string | null
        }
        Update: {
          courses_frozen_at?: string | null
          created_at?: string
          event_id?: string
          finished_at?: string | null
          instance_start?: string
          is_auto_approve?: boolean
          scheduled_start_at?: string | null
          start_mode?: string
          started_at?: string | null
          started_by?: string | null
          status?: string
          updated_at?: string
          window_closes_at?: string | null
          window_opens_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "race_sessions_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      rate_limits: {
        Row: {
          bucket: string
          count: number
          refundable_spends: string[]
          user_id: string
          window_start: string
        }
        Insert: {
          bucket: string
          count?: number
          refundable_spends?: string[]
          user_id: string
          window_start: string
        }
        Update: {
          bucket?: string
          count?: number
          refundable_spends?: string[]
          user_id?: string
          window_start?: string
        }
        Relationships: []
      }
      recipe_ingredients: {
        Row: {
          calories: number | null
          carbs_g: number | null
          external_id: string | null
          fat_g: number | null
          id: string
          item_name: string
          position: number
          protein_g: number | null
          quantity: number
          recipe_id: string
        }
        Insert: {
          calories?: number | null
          carbs_g?: number | null
          external_id?: string | null
          fat_g?: number | null
          id?: string
          item_name: string
          position: number
          protein_g?: number | null
          quantity?: number
          recipe_id: string
        }
        Update: {
          calories?: number | null
          carbs_g?: number | null
          external_id?: string | null
          fat_g?: number | null
          id?: string
          item_name?: string
          position?: number
          protein_g?: number | null
          quantity?: number
          recipe_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "recipe_ingredients_recipe_id_fkey"
            columns: ["recipe_id"]
            isOneToOne: false
            referencedRelation: "recipes"
            referencedColumns: ["id"]
          },
        ]
      }
      recipes: {
        Row: {
          created_at: string
          external_id: string | null
          id: string
          ingredient_count: number
          last_modified_at: string
          meal_slot: string | null
          name: string
          servings: number
          user_id: string
        }
        Insert: {
          created_at?: string
          external_id?: string | null
          id?: string
          ingredient_count?: number
          last_modified_at?: string
          meal_slot?: string | null
          name: string
          servings?: number
          user_id: string
        }
        Update: {
          created_at?: string
          external_id?: string | null
          id?: string
          ingredient_count?: number
          last_modified_at?: string
          meal_slot?: string | null
          name?: string
          servings?: number
          user_id?: string
        }
        Relationships: []
      }
      reports: {
        Row: {
          contact_email: string | null
          created_at: string
          id: string
          legal_hold: boolean
          notes: string | null
          organiser_club_id: string | null
          reason: string
          reporter_id: string | null
          resolution: string | null
          reviewed_at: string | null
          reviewed_by: string | null
          signed_out: boolean
          snapshot_author_id: string | null
          snapshot_body: string | null
          snapshot_image_id: string | null
          snapshot_original_body: string | null
          snapshot_sent_at: string | null
          status: string
          target_id: string
          target_kind: string
        }
        Insert: {
          contact_email?: string | null
          created_at?: string
          id?: string
          legal_hold?: boolean
          notes?: string | null
          organiser_club_id?: string | null
          reason: string
          reporter_id?: string | null
          resolution?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          signed_out?: boolean
          snapshot_author_id?: string | null
          snapshot_body?: string | null
          snapshot_image_id?: string | null
          snapshot_original_body?: string | null
          snapshot_sent_at?: string | null
          status?: string
          target_id: string
          target_kind: string
        }
        Update: {
          contact_email?: string | null
          created_at?: string
          id?: string
          legal_hold?: boolean
          notes?: string | null
          organiser_club_id?: string | null
          reason?: string
          reporter_id?: string | null
          resolution?: string | null
          reviewed_at?: string | null
          reviewed_by?: string | null
          signed_out?: boolean
          snapshot_author_id?: string | null
          snapshot_body?: string | null
          snapshot_image_id?: string | null
          snapshot_original_body?: string | null
          snapshot_sent_at?: string | null
          status?: string
          target_id?: string
          target_kind?: string
        }
        Relationships: [
          {
            foreignKeyName: "reports_organiser_club_id_fkey"
            columns: ["organiser_club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "reports_organiser_club_id_fkey"
            columns: ["organiser_club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "reports_snapshot_image_id_fkey"
            columns: ["snapshot_image_id"]
            isOneToOne: false
            referencedRelation: "direct_message_images"
            referencedColumns: ["id"]
          },
        ]
      }
      route_conditions: {
        Row: {
          condition: string
          created_at: string
          id: string
          lat: number | null
          lng: number | null
          note: string | null
          position_m: number | null
          route_id: string
          severity: string
          user_id: string
        }
        Insert: {
          condition: string
          created_at?: string
          id?: string
          lat?: number | null
          lng?: number | null
          note?: string | null
          position_m?: number | null
          route_id: string
          severity?: string
          user_id: string
        }
        Update: {
          condition?: string
          created_at?: string
          id?: string
          lat?: number | null
          lng?: number | null
          note?: string | null
          position_m?: number | null
          route_id?: string
          severity?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "route_conditions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "route_conditions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_conditions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_conditions_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      route_markers: {
        Row: {
          created_at: string
          id: string
          kind: string
          label: string
          lat: number
          lng: number
          meta: Json
          position_m: number | null
          route_id: string
          updated_at: string
          user_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          kind: string
          label: string
          lat: number
          lng: number
          meta?: Json
          position_m?: number | null
          route_id: string
          updated_at?: string
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          kind?: string
          label?: string
          lat?: number
          lng?: number
          meta?: Json
          position_m?: number | null
          route_id?: string
          updated_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "route_markers_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "route_markers_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_markers_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_markers_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      route_photos: {
        Row: {
          caption: string | null
          created_at: string
          id: string
          owner_id: string
          position_idx: number
          route_id: string
          storage_path: string
          thumb_512_path: string | null
        }
        Insert: {
          caption?: string | null
          created_at?: string
          id?: string
          owner_id: string
          position_idx?: number
          route_id: string
          storage_path: string
          thumb_512_path?: string | null
        }
        Update: {
          caption?: string | null
          created_at?: string
          id?: string
          owner_id?: string
          position_idx?: number
          route_id?: string
          storage_path?: string
          thumb_512_path?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "route_photos_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "route_photos_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_photos_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_photos_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      route_reviews: {
        Row: {
          comment: string | null
          created_at: string | null
          id: string
          rating: number
          route_id: string
          updated_at: string | null
          user_id: string
        }
        Insert: {
          comment?: string | null
          created_at?: string | null
          id?: string
          rating: number
          route_id: string
          updated_at?: string | null
          user_id: string
        }
        Update: {
          comment?: string | null
          created_at?: string | null
          id?: string
          rating?: number
          route_id?: string
          updated_at?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "route_reviews_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "route_reviews_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_reviews_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_reviews_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      route_shares: {
        Row: {
          created_at: string
          id: string
          owner_id: string
          recipient_id: string
          route_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          owner_id: string
          recipient_id: string
          route_id: string
        }
        Update: {
          created_at?: string
          id?: string
          owner_id?: string
          recipient_id?: string
          route_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "route_shares_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "route_shares_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_shares_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "route_shares_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      routes: {
        Row: {
          club_id: string | null
          created_at: string | null
          description: string | null
          distance_m: number
          elevation_m: number | null
          featured_at: string | null
          followers_only: boolean
          geom: unknown
          geom_public: unknown
          id: string
          is_featured: boolean
          is_public: boolean | null
          is_starred: boolean
          name: string
          official_distance_m: number | null
          run_count: number
          shadow_hidden: boolean
          slug: string | null
          start_point: unknown
          surface: string | null
          tags: string[]
          updated_at: string | null
          user_id: string
          waypoints: Json
        }
        Insert: {
          club_id?: string | null
          created_at?: string | null
          description?: string | null
          distance_m: number
          elevation_m?: number | null
          featured_at?: string | null
          followers_only?: boolean
          geom?: unknown
          geom_public?: unknown
          id?: string
          is_featured?: boolean
          is_public?: boolean | null
          is_starred?: boolean
          name: string
          official_distance_m?: number | null
          run_count?: number
          shadow_hidden?: boolean
          slug?: string | null
          start_point?: unknown
          surface?: string | null
          tags?: string[]
          updated_at?: string | null
          user_id: string
          waypoints: Json
        }
        Update: {
          club_id?: string | null
          created_at?: string | null
          description?: string | null
          distance_m?: number
          elevation_m?: number | null
          featured_at?: string | null
          followers_only?: boolean
          geom?: unknown
          geom_public?: unknown
          id?: string
          is_featured?: boolean
          is_public?: boolean | null
          is_starred?: boolean
          name?: string
          official_distance_m?: number | null
          run_count?: number
          shadow_hidden?: boolean
          slug?: string | null
          start_point?: unknown
          surface?: string | null
          tags?: string[]
          updated_at?: string | null
          user_id?: string
          waypoints?: Json
        }
        Relationships: [
          {
            foreignKeyName: "routes_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "routes_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      run_comment_likes: {
        Row: {
          comment_id: string
          liked_at: string
          user_id: string
        }
        Insert: {
          comment_id: string
          liked_at?: string
          user_id: string
        }
        Update: {
          comment_id?: string
          liked_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_comment_likes_comment_id_fkey"
            columns: ["comment_id"]
            isOneToOne: false
            referencedRelation: "run_comments"
            referencedColumns: ["id"]
          },
        ]
      }
      run_comments: {
        Row: {
          author_id: string
          body: string
          created_at: string
          id: string
          parent_comment_id: string | null
          run_id: string
          updated_at: string
        }
        Insert: {
          author_id: string
          body: string
          created_at?: string
          id?: string
          parent_comment_id?: string | null
          run_id: string
          updated_at?: string
        }
        Update: {
          author_id?: string
          body?: string
          created_at?: string
          id?: string
          parent_comment_id?: string | null
          run_id?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_comments_parent_comment_id_fkey"
            columns: ["parent_comment_id"]
            isOneToOne: false
            referencedRelation: "run_comments"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_comments_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_comments_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_comments_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_comments_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_deletions: {
        Row: {
          deleted_at: string
          gone_on_strava: boolean
          run_id: string
          user_id: string
        }
        Insert: {
          deleted_at?: string
          gone_on_strava?: boolean
          run_id: string
          user_id: string
        }
        Update: {
          deleted_at?: string
          gone_on_strava?: boolean
          run_id?: string
          user_id?: string
        }
        Relationships: []
      }
      run_gear: {
        Row: {
          created_at: string
          gear_id: string
          run_id: string
        }
        Insert: {
          created_at?: string
          gear_id: string
          run_id: string
        }
        Update: {
          created_at?: string
          gear_id?: string
          run_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_gear_gear_id_fkey"
            columns: ["gear_id"]
            isOneToOne: false
            referencedRelation: "gear"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_gear_gear_id_fkey"
            columns: ["gear_id"]
            isOneToOne: false
            referencedRelation: "gear_with_distance"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_gear_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_gear_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_gear_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_gear_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_kudos: {
        Row: {
          given_at: string
          run_id: string
          user_id: string
        }
        Insert: {
          given_at?: string
          run_id: string
          user_id: string
        }
        Update: {
          given_at?: string
          run_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_kudos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_kudos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_kudos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_kudos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_matched_tracks: {
        Row: {
          algorithm: string | null
          algorithm_version: string | null
          attempts: number
          created_at: string
          error_message: string | null
          matched_at: string | null
          matched_track_url: string | null
          run_id: string
          source_track_url: string | null
          status: string
          updated_at: string
        }
        Insert: {
          algorithm?: string | null
          algorithm_version?: string | null
          attempts?: number
          created_at?: string
          error_message?: string | null
          matched_at?: string | null
          matched_track_url?: string | null
          run_id: string
          source_track_url?: string | null
          status?: string
          updated_at?: string
        }
        Update: {
          algorithm?: string | null
          algorithm_version?: string | null
          attempts?: number
          created_at?: string
          error_message?: string | null
          matched_at?: string | null
          matched_track_url?: string | null
          run_id?: string
          source_track_url?: string | null
          status?: string
          updated_at?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_matched_tracks_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_matched_tracks_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_matched_tracks_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_matched_tracks_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_motion: {
        Row: {
          axis_distance_m: number | null
          computed_at: string
          moving_time_s: number | null
          run_id: string
          splits_km: Json
          splits_mi: Json
          track_url: string
          track_version: string
          user_id: string
        }
        Insert: {
          axis_distance_m?: number | null
          computed_at?: string
          moving_time_s?: number | null
          run_id: string
          splits_km?: Json
          splits_mi?: Json
          track_url: string
          track_version: string
          user_id: string
        }
        Update: {
          axis_distance_m?: number | null
          computed_at?: string
          moving_time_s?: number | null
          run_id?: string
          splits_km?: Json
          splits_mi?: Json
          track_url?: string
          track_version?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_motion_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_motion_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_motion_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_motion_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_photos: {
        Row: {
          caption: string | null
          created_at: string
          event_id: string | null
          event_instance_start: string | null
          hidden_at: string | null
          hidden_by: string | null
          id: string
          owner_id: string
          position_idx: number
          race_gallery: boolean
          run_id: string | null
          storage_path: string
          thumb_512_path: string | null
        }
        Insert: {
          caption?: string | null
          created_at?: string
          event_id?: string | null
          event_instance_start?: string | null
          hidden_at?: string | null
          hidden_by?: string | null
          id?: string
          owner_id: string
          position_idx?: number
          race_gallery?: boolean
          run_id?: string | null
          storage_path: string
          thumb_512_path?: string | null
        }
        Update: {
          caption?: string | null
          created_at?: string
          event_id?: string | null
          event_instance_start?: string | null
          hidden_at?: string | null
          hidden_by?: string | null
          id?: string
          owner_id?: string
          position_idx?: number
          race_gallery?: boolean
          run_id?: string | null
          storage_path?: string
          thumb_512_path?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "run_photos_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_photos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_photos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_photos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_photos_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_reactions: {
        Row: {
          reacted_at: string
          reaction: string
          run_id: string
          user_id: string
        }
        Insert: {
          reacted_at?: string
          reaction: string
          run_id: string
          user_id: string
        }
        Update: {
          reacted_at?: string
          reaction?: string
          run_id?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_reactions_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_reactions_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_reactions_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_reactions_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_route_coverage: {
        Row: {
          covered_m: number
          is_attempt: boolean
          measure_version: number
          reversed: boolean
          route_id: string
          route_m: number
          run_id: string
          scored_at: string
          track_version: string
        }
        Insert: {
          covered_m: number
          is_attempt: boolean
          measure_version: number
          reversed: boolean
          route_id: string
          route_m: number
          run_id: string
          scored_at?: string
          track_version: string
        }
        Update: {
          covered_m?: number
          is_attempt?: boolean
          measure_version?: number
          reversed?: boolean
          route_id?: string
          route_m?: number
          run_id?: string
          scored_at?: string
          track_version?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_route_coverage_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "run_route_coverage_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_route_coverage_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_route_coverage_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_route_coverage_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_route_coverage_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_route_coverage_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_route_coverage_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_shares: {
        Row: {
          created_at: string
          id: string
          owner_id: string
          recipient_id: string
          run_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          owner_id: string
          recipient_id: string
          run_id: string
        }
        Update: {
          created_at?: string
          id?: string
          owner_id?: string
          recipient_id?: string
          run_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_shares_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_shares_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_shares_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_shares_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      run_track_extents: {
        Row: {
          courses_scored_at: string | null
          max_lat: number
          max_lng: number
          min_lat: number
          min_lng: number
          run_id: string
          scored_activity_type: string | null
          scored_at: string
          track_version: string
        }
        Insert: {
          courses_scored_at?: string | null
          max_lat: number
          max_lng: number
          min_lat: number
          min_lng: number
          run_id: string
          scored_activity_type?: string | null
          scored_at?: string
          track_version: string
        }
        Update: {
          courses_scored_at?: string | null
          max_lat?: number
          max_lng?: number
          min_lat?: number
          min_lng?: number
          run_id?: string
          scored_activity_type?: string | null
          scored_at?: string
          track_version?: string
        }
        Relationships: [
          {
            foreignKeyName: "run_track_extents_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_track_extents_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_track_extents_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "run_track_extents_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: true
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
        ]
      }
      runs: {
        Row: {
          activity_type: string
          concluded_at: string | null
          created_at: string | null
          distance_m: number
          duration_s: number
          elevation_gain_m: number | null
          event_id: string | null
          external_id: string | null
          fastest_10k_s: number | null
          fastest_5k_s: number | null
          fastest_half_marathon_s: number | null
          fastest_marathon_s: number | null
          followers_only: boolean
          hr_series_url: string | null
          id: string
          is_dnf: boolean
          is_public: boolean | null
          metadata: Json | null
          race_listing_id: string | null
          route_id: string | null
          safety_audience: boolean
          source: string
          started_at: string
          track_url: string | null
          updated_at: string | null
          user_id: string
        }
        Insert: {
          activity_type?: string
          concluded_at?: string | null
          created_at?: string | null
          distance_m: number
          duration_s: number
          elevation_gain_m?: number | null
          event_id?: string | null
          external_id?: string | null
          fastest_10k_s?: number | null
          fastest_5k_s?: number | null
          fastest_half_marathon_s?: number | null
          fastest_marathon_s?: number | null
          followers_only?: boolean
          hr_series_url?: string | null
          id?: string
          is_dnf?: boolean
          is_public?: boolean | null
          metadata?: Json | null
          race_listing_id?: string | null
          route_id?: string | null
          safety_audience?: boolean
          source: string
          started_at: string
          track_url?: string | null
          updated_at?: string | null
          user_id: string
        }
        Update: {
          activity_type?: string
          concluded_at?: string | null
          created_at?: string | null
          distance_m?: number
          duration_s?: number
          elevation_gain_m?: number | null
          event_id?: string | null
          external_id?: string | null
          fastest_10k_s?: number | null
          fastest_5k_s?: number | null
          fastest_half_marathon_s?: number | null
          fastest_marathon_s?: number | null
          followers_only?: boolean
          hr_series_url?: string | null
          id?: string
          is_dnf?: boolean
          is_public?: boolean | null
          metadata?: Json | null
          race_listing_id?: string | null
          route_id?: string | null
          safety_audience?: boolean
          source?: string
          started_at?: string
          track_url?: string | null
          updated_at?: string | null
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "runs_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "runs_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      safety_contacts: {
        Row: {
          confirm_token: string
          confirmed_at: string | null
          contact_email: string
          contact_phone: string | null
          contact_user_id: string | null
          created_at: string
          id: string
          owner_id: string
          sms_opt_in_at: string | null
          updated_at: string
        }
        Insert: {
          confirm_token?: string
          confirmed_at?: string | null
          contact_email: string
          contact_phone?: string | null
          contact_user_id?: string | null
          created_at?: string
          id?: string
          owner_id: string
          sms_opt_in_at?: string | null
          updated_at?: string
        }
        Update: {
          confirm_token?: string
          confirmed_at?: string | null
          contact_email?: string
          contact_phone?: string | null
          contact_user_id?: string | null
          created_at?: string
          id?: string
          owner_id?: string
          sms_opt_in_at?: string | null
          updated_at?: string
        }
        Relationships: []
      }
      saved_routes: {
        Row: {
          route_id: string
          saved_at: string
          user_id: string
        }
        Insert: {
          route_id: string
          saved_at?: string
          user_id: string
        }
        Update: {
          route_id?: string
          saved_at?: string
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "saved_routes_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "saved_routes_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "saved_routes_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "saved_routes_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      segment_efforts: {
        Row: {
          created_at: string
          id: string
          run_id: string
          segment_id: string
          started_at: string
          time_seconds: number
          user_id: string
        }
        Insert: {
          created_at?: string
          id?: string
          run_id: string
          segment_id: string
          started_at: string
          time_seconds: number
          user_id: string
        }
        Update: {
          created_at?: string
          id?: string
          run_id?: string
          segment_id?: string
          started_at?: string
          time_seconds?: number
          user_id?: string
        }
        Relationships: [
          {
            foreignKeyName: "segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "coached_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "public_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "segment_efforts_run_id_fkey"
            columns: ["run_id"]
            isOneToOne: false
            referencedRelation: "shared_runs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "segment_efforts_segment_id_fkey"
            columns: ["segment_id"]
            isOneToOne: false
            referencedRelation: "segments"
            referencedColumns: ["id"]
          },
        ]
      }
      segments: {
        Row: {
          author_id: string | null
          created_at: string
          end_distance_m: number
          id: string
          length_m: number | null
          name: string
          route_id: string
          start_distance_m: number
        }
        Insert: {
          author_id?: string | null
          created_at?: string
          end_distance_m: number
          id?: string
          length_m?: number | null
          name: string
          route_id: string
          start_distance_m: number
        }
        Update: {
          author_id?: string | null
          created_at?: string
          end_distance_m?: number
          id?: string
          length_m?: number | null
          name?: string
          route_id?: string
          start_distance_m?: number
        }
        Relationships: [
          {
            foreignKeyName: "segments_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["course_route_id"]
          },
          {
            foreignKeyName: "segments_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "public_routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "segments_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "routes"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "segments_route_id_fkey"
            columns: ["route_id"]
            isOneToOne: false
            referencedRelation: "shared_routes"
            referencedColumns: ["id"]
          },
        ]
      }
      session_plan_blocks: {
        Row: {
          id: string
          name: string | null
          plan_id: string
          position: number
          rest_between_rounds_s: number | null
          rest_between_s: number | null
          rounds: number
        }
        Insert: {
          id?: string
          name?: string | null
          plan_id: string
          position: number
          rest_between_rounds_s?: number | null
          rest_between_s?: number | null
          rounds?: number
        }
        Update: {
          id?: string
          name?: string | null
          plan_id?: string
          position?: number
          rest_between_rounds_s?: number | null
          rest_between_s?: number | null
          rounds?: number
        }
        Relationships: [
          {
            foreignKeyName: "session_plan_blocks_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "session_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      session_plan_items: {
        Row: {
          block_id: string | null
          cue: string | null
          duration_s: number | null
          id: string
          kind: string
          movement_name: string
          per_side: boolean
          plan_id: string
          position: number
          repeats: number
          reps: number | null
          rest_s: number | null
          side_order: string
          tempo: string | null
        }
        Insert: {
          block_id?: string | null
          cue?: string | null
          duration_s?: number | null
          id?: string
          kind?: string
          movement_name: string
          per_side?: boolean
          plan_id: string
          position: number
          repeats?: number
          reps?: number | null
          rest_s?: number | null
          side_order?: string
          tempo?: string | null
        }
        Update: {
          block_id?: string | null
          cue?: string | null
          duration_s?: number | null
          id?: string
          kind?: string
          movement_name?: string
          per_side?: boolean
          plan_id?: string
          position?: number
          repeats?: number
          reps?: number | null
          rest_s?: number | null
          side_order?: string
          tempo?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "session_plan_items_block_id_fkey"
            columns: ["block_id"]
            isOneToOne: false
            referencedRelation: "session_plan_blocks"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_plan_items_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "session_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      session_plans: {
        Row: {
          author_id: string
          checkin_label: string | null
          club_id: string | null
          created_at: string
          discipline: string | null
          equipment: string | null
          est_duration_min: number | null
          from_club_template: boolean
          id: string
          is_public: boolean
          title: string
          updated_at: string
          wait_between_steps: boolean
        }
        Insert: {
          author_id: string
          checkin_label?: string | null
          club_id?: string | null
          created_at?: string
          discipline?: string | null
          equipment?: string | null
          est_duration_min?: number | null
          from_club_template?: boolean
          id?: string
          is_public?: boolean
          title: string
          updated_at?: string
          wait_between_steps?: boolean
        }
        Update: {
          author_id?: string
          checkin_label?: string | null
          club_id?: string | null
          created_at?: string
          discipline?: string | null
          equipment?: string | null
          est_duration_min?: number | null
          from_club_template?: boolean
          id?: string
          is_public?: boolean
          title?: string
          updated_at?: string
          wait_between_steps?: boolean
        }
        Relationships: [
          {
            foreignKeyName: "session_plans_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "session_plans_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
        ]
      }
      sign_in_devices: {
        Row: {
          browser: string
          first_seen_at: string
          last_seen_at: string
          platform: string
          user_id: string
        }
        Insert: {
          browser: string
          first_seen_at?: string
          last_seen_at?: string
          platform: string
          user_id: string
        }
        Update: {
          browser?: string
          first_seen_at?: string
          last_seen_at?: string
          platform?: string
          user_id?: string
        }
        Relationships: []
      }
      training_plan_drafts: {
        Row: {
          client_id: string | null
          client_name: string | null
          created_at: string
          decided_at: string | null
          expires_at: string
          fingerprint: string
          hidden_activities: number
          id: string
          overlap: string
          plan: Json
          plan_id: string | null
          reasons: Json
          replaces: Json
          request_id: string | null
          status: string
          user_id: string
          verdict: string
          weeks: Json
        }
        Insert: {
          client_id?: string | null
          client_name?: string | null
          created_at?: string
          decided_at?: string | null
          expires_at?: string
          fingerprint: string
          hidden_activities?: number
          id?: string
          overlap: string
          plan: Json
          plan_id?: string | null
          reasons?: Json
          replaces?: Json
          request_id?: string | null
          status?: string
          user_id: string
          verdict: string
          weeks: Json
        }
        Update: {
          client_id?: string | null
          client_name?: string | null
          created_at?: string
          decided_at?: string | null
          expires_at?: string
          fingerprint?: string
          hidden_activities?: number
          id?: string
          overlap?: string
          plan?: Json
          plan_id?: string | null
          reasons?: Json
          replaces?: Json
          request_id?: string | null
          status?: string
          user_id?: string
          verdict?: string
          weeks?: Json
        }
        Relationships: [
          {
            foreignKeyName: "training_plan_drafts_plan_id_fkey"
            columns: ["plan_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
        ]
      }
      training_plans: {
        Row: {
          assigned_by_coach_id: string | null
          club_id: string | null
          created_at: string | null
          current_5k_seconds: number | null
          days_per_week: number
          end_date: string
          goal_distance_m: number
          goal_event: Database["public"]["Enums"]["goal_event"]
          goal_time_seconds: number | null
          id: string
          is_public_template: boolean
          is_template: boolean
          last_pause_ended_at: string | null
          last_pause_started_at: string | null
          library_copy_id: string | null
          name: string
          notes: string | null
          parent_template_id: string | null
          paused_at: string | null
          race_listing_id: string | null
          rules: Json | null
          source: string
          source_author_id: string | null
          start_date: string
          status: string
          trimmed_at: string | null
          updated_at: string | null
          user_id: string
          vdot: number | null
        }
        Insert: {
          assigned_by_coach_id?: string | null
          club_id?: string | null
          created_at?: string | null
          current_5k_seconds?: number | null
          days_per_week?: number
          end_date: string
          goal_distance_m: number
          goal_event: Database["public"]["Enums"]["goal_event"]
          goal_time_seconds?: number | null
          id?: string
          is_public_template?: boolean
          is_template?: boolean
          last_pause_ended_at?: string | null
          last_pause_started_at?: string | null
          library_copy_id?: string | null
          name: string
          notes?: string | null
          parent_template_id?: string | null
          paused_at?: string | null
          race_listing_id?: string | null
          rules?: Json | null
          source?: string
          source_author_id?: string | null
          start_date: string
          status?: string
          trimmed_at?: string | null
          updated_at?: string | null
          user_id: string
          vdot?: number | null
        }
        Update: {
          assigned_by_coach_id?: string | null
          club_id?: string | null
          created_at?: string | null
          current_5k_seconds?: number | null
          days_per_week?: number
          end_date?: string
          goal_distance_m?: number
          goal_event?: Database["public"]["Enums"]["goal_event"]
          goal_time_seconds?: number | null
          id?: string
          is_public_template?: boolean
          is_template?: boolean
          last_pause_ended_at?: string | null
          last_pause_started_at?: string | null
          library_copy_id?: string | null
          name?: string
          notes?: string | null
          parent_template_id?: string | null
          paused_at?: string | null
          race_listing_id?: string | null
          rules?: Json | null
          source?: string
          source_author_id?: string | null
          start_date?: string
          status?: string
          trimmed_at?: string | null
          updated_at?: string | null
          user_id?: string
          vdot?: number | null
        }
        Relationships: [
          {
            foreignKeyName: "training_plans_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "clubs"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "training_plans_club_id_fkey"
            columns: ["club_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["organiser_club_id"]
          },
          {
            foreignKeyName: "training_plans_library_copy_id_fkey"
            columns: ["library_copy_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "training_plans_parent_template_id_fkey"
            columns: ["parent_template_id"]
            isOneToOne: false
            referencedRelation: "training_plans"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "training_plans_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "training_plans_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
        ]
      }
      unmatched_payments: {
        Row: {
          amount_cents: number | null
          created_at: string
          currency: string | null
          event_id: string | null
          failed_refund_at: string[]
          failed_refund_cents: number[]
          failed_refund_ids: string[]
          id: string
          instance_start: string | null
          paid_event_id: string | null
          paid_instance_start: string | null
          part_refunded_at: string | null
          reason: string
          record_id: string | null
          refunded_at: string | null
          state: string
          state_changed_at: string
          stripe_payment_intent_id: string
        }
        Insert: {
          amount_cents?: number | null
          created_at?: string
          currency?: string | null
          event_id?: string | null
          failed_refund_at?: string[]
          failed_refund_cents?: number[]
          failed_refund_ids?: string[]
          id?: string
          instance_start?: string | null
          paid_event_id?: string | null
          paid_instance_start?: string | null
          part_refunded_at?: string | null
          reason: string
          record_id?: string | null
          refunded_at?: string | null
          state: string
          state_changed_at?: string
          stripe_payment_intent_id: string
        }
        Update: {
          amount_cents?: number | null
          created_at?: string
          currency?: string | null
          event_id?: string | null
          failed_refund_at?: string[]
          failed_refund_cents?: number[]
          failed_refund_ids?: string[]
          id?: string
          instance_start?: string | null
          paid_event_id?: string | null
          paid_instance_start?: string | null
          part_refunded_at?: string | null
          reason?: string
          record_id?: string | null
          refunded_at?: string | null
          state?: string
          state_changed_at?: string
          stripe_payment_intent_id?: string
        }
        Relationships: []
      }
      us_zcta_points: {
        Row: {
          lat: number
          lng: number
          zcta: string
        }
        Insert: {
          lat: number
          lng: number
          zcta: string
        }
        Update: {
          lat?: number
          lng?: number
          zcta?: string
        }
        Relationships: []
      }
      user_blocks: {
        Row: {
          blocked_id: string
          blocker_id: string
          created_at: string
          reason: string | null
        }
        Insert: {
          blocked_id: string
          blocker_id: string
          created_at?: string
          reason?: string | null
        }
        Update: {
          blocked_id?: string
          blocker_id?: string
          created_at?: string
          reason?: string | null
        }
        Relationships: []
      }
      user_coach_usage: {
        Row: {
          message_count: number
          usage_date: string
          user_id: string
        }
        Insert: {
          message_count?: number
          usage_date?: string
          user_id: string
        }
        Update: {
          message_count?: number
          usage_date?: string
          user_id?: string
        }
        Relationships: []
      }
      user_device_settings: {
        Row: {
          device_id: string
          label: string | null
          last_seen_at: string
          platform: string
          prefs: Json
          updated_at: string
          user_id: string
        }
        Insert: {
          device_id: string
          label?: string | null
          last_seen_at?: string
          platform: string
          prefs?: Json
          updated_at?: string
          user_id: string
        }
        Update: {
          device_id?: string
          label?: string | null
          last_seen_at?: string
          platform?: string
          prefs?: Json
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      user_follows: {
        Row: {
          followed_at: string
          followee_id: string
          follower_id: string
        }
        Insert: {
          followed_at?: string
          followee_id: string
          follower_id: string
        }
        Update: {
          followed_at?: string
          followee_id?: string
          follower_id?: string
        }
        Relationships: []
      }
      user_profiles: {
        Row: {
          age_confirmed_at: string | null
          ai_disclosure_version: number | null
          avatar_url: string | null
          billing_issue_at: string | null
          coach_consent_at: string | null
          created_at: string | null
          date_of_birth: string | null
          display_name: string | null
          gender: string | null
          handle: string | null
          health_data_consent_at: string | null
          height_cm: number | null
          id: string
          onboarded_at: string | null
          parkrun_number: string | null
          preferred_unit: string | null
          profile_private: boolean
          shadow_hidden: boolean
          subscription_at: string | null
          subscription_tier: string | null
          terms_accepted_at: string | null
          tier_updated_event_ts: number | null
        }
        Insert: {
          age_confirmed_at?: string | null
          ai_disclosure_version?: number | null
          avatar_url?: string | null
          billing_issue_at?: string | null
          coach_consent_at?: string | null
          created_at?: string | null
          date_of_birth?: string | null
          display_name?: string | null
          gender?: string | null
          handle?: string | null
          health_data_consent_at?: string | null
          height_cm?: number | null
          id: string
          onboarded_at?: string | null
          parkrun_number?: string | null
          preferred_unit?: string | null
          profile_private?: boolean
          shadow_hidden?: boolean
          subscription_at?: string | null
          subscription_tier?: string | null
          terms_accepted_at?: string | null
          tier_updated_event_ts?: number | null
        }
        Update: {
          age_confirmed_at?: string | null
          ai_disclosure_version?: number | null
          avatar_url?: string | null
          billing_issue_at?: string | null
          coach_consent_at?: string | null
          created_at?: string | null
          date_of_birth?: string | null
          display_name?: string | null
          gender?: string | null
          handle?: string | null
          health_data_consent_at?: string | null
          height_cm?: number | null
          id?: string
          onboarded_at?: string | null
          parkrun_number?: string | null
          preferred_unit?: string | null
          profile_private?: boolean
          shadow_hidden?: boolean
          subscription_at?: string | null
          subscription_tier?: string | null
          terms_accepted_at?: string | null
          tier_updated_event_ts?: number | null
        }
        Relationships: []
      }
      user_saved_places: {
        Row: {
          lat: number
          lng: number
          updated_at: string
          user_id: string
        }
        Insert: {
          lat: number
          lng: number
          updated_at?: string
          user_id: string
        }
        Update: {
          lat?: number
          lng?: number
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      user_settings: {
        Row: {
          discoverable_area: unknown
          discoverable_area_label: string | null
          dm_read_receipts: boolean
          dm_requests: boolean
          prefs: Json
          updated_at: string
          user_id: string
        }
        Insert: {
          discoverable_area?: unknown
          discoverable_area_label?: string | null
          dm_read_receipts?: boolean
          dm_requests?: boolean
          prefs?: Json
          updated_at?: string
          user_id: string
        }
        Update: {
          discoverable_area?: unknown
          discoverable_area_label?: string | null
          dm_read_receipts?: boolean
          dm_requests?: boolean
          prefs?: Json
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      water_app_additions: {
        Row: {
          client_id: string
          created_at: string
          day: string
          id: string
          ml: number
          request_id: string
          requested_ml: number
          user_id: string
        }
        Insert: {
          client_id: string
          created_at?: string
          day: string
          id?: string
          ml: number
          request_id: string
          requested_ml: number
          user_id: string
        }
        Update: {
          client_id?: string
          created_at?: string
          day?: string
          id?: string
          ml?: number
          request_id?: string
          requested_ml?: number
          user_id?: string
        }
        Relationships: []
      }
      water_intake: {
        Row: {
          app_ml: number
          day: string
          ml: number
          updated_at: string
          user_id: string
        }
        Insert: {
          app_ml?: number
          day: string
          ml: number
          updated_at?: string
          user_id: string
        }
        Update: {
          app_ml?: number
          day?: string
          ml?: number
          updated_at?: string
          user_id?: string
        }
        Relationships: []
      }
      webhook_events: {
        Row: {
          event_id: string
          processing_until: string | null
          provider: string
          received_at: string
        }
        Insert: {
          event_id: string
          processing_until?: string | null
          provider: string
          received_at?: string
        }
        Update: {
          event_id?: string
          processing_until?: string | null
          provider?: string
          received_at?: string
        }
        Relationships: []
      }
    }
    Views: {
      activities: {
        Row: {
          id: string | null
          is_public: boolean | null
          kind: string | null
          started_at: string | null
          summary: Json | null
          user_id: string | null
        }
        Relationships: []
      }
      coached_runs: {
        Row: {
          id: string | null
          is_public: boolean | null
          metadata: Json | null
          user_id: string | null
        }
        Insert: {
          id?: string | null
          is_public?: boolean | null
          metadata?: never
          user_id?: string | null
        }
        Update: {
          id?: string | null
          is_public?: boolean | null
          metadata?: never
          user_id?: string | null
        }
        Relationships: []
      }
      event_results_redacted: {
        Row: {
          age_grade_pct: number | null
          bib: string | null
          chip_time_s: number | null
          clock_offset_ms: number | null
          course_id: string | null
          created_at: string | null
          distance_m: number | null
          duration_s: number | null
          event_id: string | null
          finish_detection: string | null
          finish_method: string | null
          finisher_name: string | null
          finisher_status: string | null
          gun_time_s: number | null
          id: string | null
          instance_start: string | null
          needs_review: boolean | null
          note: string | null
          organiser_approved: boolean | null
          rank: number | null
          run_id: string | null
          start_detection: string | null
          updated_at: string | null
          user_id: string | null
        }
        Relationships: [
          {
            foreignKeyName: "event_results_course_id_fkey"
            columns: ["course_id"]
            isOneToOne: false
            referencedRelation: "event_courses"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "event_results_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      gear_with_distance: {
        Row: {
          brand: string | null
          created_at: string | null
          id: string | null
          is_default: boolean | null
          kind: string | null
          model: string | null
          name: string | null
          notes: string | null
          owner_id: string | null
          purchased_at: string | null
          retired_at: string | null
          run_count: number | null
          target_distance_m: number | null
          total_distance_m: number | null
          updated_at: string | null
        }
        Relationships: []
      }
      park_collection_units: {
        Row: {
          collection_id: string | null
          collection_slug: string | null
          has_open_course: boolean | null
          park_id: string | null
          unit_key: string | null
        }
        Relationships: []
      }
      public_food_log: {
        Row: {
          calories: number | null
          carbs_g: number | null
          created_at: string | null
          fat_g: number | null
          id: string | null
          is_public: boolean | null
          item_name: string | null
          meal_slot: string | null
          protein_g: number | null
          started_at: string | null
          user_id: string | null
        }
        Insert: {
          calories?: number | null
          carbs_g?: number | null
          created_at?: string | null
          fat_g?: number | null
          id?: string | null
          is_public?: boolean | null
          item_name?: string | null
          meal_slot?: string | null
          protein_g?: number | null
          started_at?: string | null
          user_id?: string | null
        }
        Update: {
          calories?: number | null
          carbs_g?: number | null
          created_at?: string | null
          fat_g?: number | null
          id?: string | null
          is_public?: boolean | null
          item_name?: string | null
          meal_slot?: string | null
          protein_g?: number | null
          started_at?: string | null
          user_id?: string | null
        }
        Relationships: []
      }
      public_gym_routines: {
        Row: {
          author_id: string | null
          club_id: string | null
          created_at: string | null
          exercise_count: number | null
          id: string | null
          is_official: boolean | null
          is_public_template: boolean | null
          notes: string | null
          periodisation: string | null
          title: string | null
        }
        Insert: {
          author_id?: string | null
          club_id?: never
          created_at?: string | null
          exercise_count?: number | null
          id?: string | null
          is_official?: never
          is_public_template?: boolean | null
          notes?: string | null
          periodisation?: string | null
          title?: string | null
        }
        Update: {
          author_id?: string | null
          club_id?: never
          created_at?: string | null
          exercise_count?: number | null
          id?: string | null
          is_official?: never
          is_public_template?: boolean | null
          notes?: string | null
          periodisation?: string | null
          title?: string | null
        }
        Relationships: []
      }
      public_gym_sets: {
        Row: {
          duration_s: number | null
          exercise_name: string | null
          id: string | null
          reps: number | null
          set_index: number | null
          weight_kg: number | null
          workout_id: string | null
        }
        Relationships: [
          {
            foreignKeyName: "gym_sets_workout_id_fkey"
            columns: ["workout_id"]
            isOneToOne: false
            referencedRelation: "gym_workouts"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "gym_sets_workout_id_fkey"
            columns: ["workout_id"]
            isOneToOne: false
            referencedRelation: "public_gym_workouts"
            referencedColumns: ["id"]
          },
        ]
      }
      public_gym_workouts: {
        Row: {
          created_at: string | null
          duration_s: number | null
          id: string | null
          is_public: boolean | null
          set_count: number | null
          started_at: string | null
          title: string | null
          user_id: string | null
          volume_kg: number | null
        }
        Insert: {
          created_at?: string | null
          duration_s?: number | null
          id?: string | null
          is_public?: boolean | null
          set_count?: number | null
          started_at?: string | null
          title?: string | null
          user_id?: string | null
          volume_kg?: number | null
        }
        Update: {
          created_at?: string | null
          duration_s?: number | null
          id?: string | null
          is_public?: boolean | null
          set_count?: number | null
          started_at?: string | null
          title?: string | null
          user_id?: string | null
          volume_kg?: number | null
        }
        Relationships: []
      }
      public_profiles: {
        Row: {
          avatar_url: string | null
          display_name: string | null
          id: string | null
        }
        Insert: {
          avatar_url?: string | null
          display_name?: string | null
          id?: string | null
        }
        Update: {
          avatar_url?: string | null
          display_name?: string | null
          id?: string | null
        }
        Relationships: []
      }
      public_race_listings: {
        Row: {
          course_checked_at: string | null
          course_distance_m: number | null
          course_elevation_m: number | null
          course_route_id: string | null
          course_source: string | null
          course_surface: string | null
          course_updated_at: string | null
          created_at: string | null
          distance_m: number | null
          entry_url: string | null
          id: string | null
          is_verified: boolean | null
          location_label: string | null
          location_point: unknown
          name: string | null
          organiser_club_id: string | null
          organiser_club_name: string | null
          organiser_club_slug: string | null
          organiser_is_official: boolean | null
          provider: string | null
          provider_race_id: string | null
          race_date: string | null
          results_url: string | null
          updated_at: string | null
        }
        Relationships: []
      }
      public_routes: {
        Row: {
          club_id: string | null
          created_at: string | null
          distance_m: number | null
          elevation_m: number | null
          featured_at: string | null
          id: string | null
          is_featured: boolean | null
          is_official: boolean | null
          is_public: boolean | null
          name: string | null
          official_distance_m: number | null
          run_count: number | null
          slug: string | null
          surface: string | null
          tags: string[] | null
          updated_at: string | null
          user_id: string | null
        }
        Insert: {
          club_id?: never
          created_at?: string | null
          distance_m?: number | null
          elevation_m?: number | null
          featured_at?: string | null
          id?: string | null
          is_featured?: boolean | null
          is_official?: never
          is_public?: boolean | null
          name?: string | null
          official_distance_m?: number | null
          run_count?: number | null
          slug?: string | null
          surface?: string | null
          tags?: string[] | null
          updated_at?: string | null
          user_id?: string | null
        }
        Update: {
          club_id?: never
          created_at?: string | null
          distance_m?: number | null
          elevation_m?: number | null
          featured_at?: string | null
          id?: string | null
          is_featured?: boolean | null
          is_official?: never
          is_public?: boolean | null
          name?: string | null
          official_distance_m?: number | null
          run_count?: number | null
          slug?: string | null
          surface?: string | null
          tags?: string[] | null
          updated_at?: string | null
          user_id?: string | null
        }
        Relationships: []
      }
      public_runs: {
        Row: {
          activity_type: string | null
          concluded_at: string | null
          created_at: string | null
          distance_m: number | null
          duration_s: number | null
          elevation_gain_m: number | null
          event_id: string | null
          fastest_10k_s: number | null
          fastest_5k_s: number | null
          fastest_half_marathon_s: number | null
          fastest_marathon_s: number | null
          has_track: boolean | null
          id: string | null
          is_dnf: boolean | null
          is_public: boolean | null
          metadata: Json | null
          race_listing_id: string | null
          route_id: string | null
          source: string | null
          started_at: string | null
          user_id: string | null
        }
        Insert: {
          activity_type?: string | null
          concluded_at?: string | null
          created_at?: string | null
          distance_m?: number | null
          duration_s?: number | null
          elevation_gain_m?: number | null
          event_id?: never
          fastest_10k_s?: number | null
          fastest_5k_s?: number | null
          fastest_half_marathon_s?: number | null
          fastest_marathon_s?: number | null
          has_track?: never
          id?: string | null
          is_dnf?: boolean | null
          is_public?: boolean | null
          metadata?: never
          race_listing_id?: string | null
          route_id?: never
          source?: string | null
          started_at?: string | null
          user_id?: string | null
        }
        Update: {
          activity_type?: string | null
          concluded_at?: string | null
          created_at?: string | null
          distance_m?: number | null
          duration_s?: number | null
          elevation_gain_m?: number | null
          event_id?: never
          fastest_10k_s?: number | null
          fastest_5k_s?: number | null
          fastest_half_marathon_s?: number | null
          fastest_marathon_s?: number | null
          has_track?: never
          id?: string | null
          is_dnf?: boolean | null
          is_public?: boolean | null
          metadata?: never
          race_listing_id?: string | null
          route_id?: never
          source?: string | null
          started_at?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "runs_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
        ]
      }
      race_sessions_redacted: {
        Row: {
          courses_frozen_at: string | null
          created_at: string | null
          effective_status: string | null
          event_id: string | null
          finished_at: string | null
          instance_start: string | null
          is_auto_approve: boolean | null
          scheduled_start_at: string | null
          start_mode: string | null
          started_at: string | null
          started_by: string | null
          status: string | null
          updated_at: string | null
          window_closes_at: string | null
          window_opens_at: string | null
        }
        Insert: {
          courses_frozen_at?: string | null
          created_at?: string | null
          effective_status?: never
          event_id?: string | null
          finished_at?: string | null
          instance_start?: string | null
          is_auto_approve?: never
          scheduled_start_at?: string | null
          start_mode?: string | null
          started_at?: string | null
          started_by?: never
          status?: string | null
          updated_at?: string | null
          window_closes_at?: string | null
          window_opens_at?: string | null
        }
        Update: {
          courses_frozen_at?: string | null
          created_at?: string | null
          effective_status?: never
          event_id?: string | null
          finished_at?: string | null
          instance_start?: string | null
          is_auto_approve?: never
          scheduled_start_at?: string | null
          start_mode?: string | null
          started_at?: string | null
          started_by?: never
          status?: string | null
          updated_at?: string | null
          window_closes_at?: string | null
          window_opens_at?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "race_sessions_event_id_fkey"
            columns: ["event_id"]
            isOneToOne: false
            referencedRelation: "events"
            referencedColumns: ["id"]
          },
        ]
      }
      shared_routes: {
        Row: {
          club_id: string | null
          created_at: string | null
          distance_m: number | null
          elevation_m: number | null
          featured_at: string | null
          id: string | null
          is_featured: boolean | null
          is_official: boolean | null
          is_public: boolean | null
          name: string | null
          official_distance_m: number | null
          run_count: number | null
          slug: string | null
          surface: string | null
          tags: string[] | null
          updated_at: string | null
          user_id: string | null
        }
        Insert: {
          club_id?: never
          created_at?: string | null
          distance_m?: number | null
          elevation_m?: number | null
          featured_at?: string | null
          id?: string | null
          is_featured?: boolean | null
          is_official?: never
          is_public?: boolean | null
          name?: string | null
          official_distance_m?: number | null
          run_count?: number | null
          slug?: string | null
          surface?: string | null
          tags?: string[] | null
          updated_at?: string | null
          user_id?: string | null
        }
        Update: {
          club_id?: never
          created_at?: string | null
          distance_m?: number | null
          elevation_m?: number | null
          featured_at?: string | null
          id?: string | null
          is_featured?: boolean | null
          is_official?: never
          is_public?: boolean | null
          name?: string | null
          official_distance_m?: number | null
          run_count?: number | null
          slug?: string | null
          surface?: string | null
          tags?: string[] | null
          updated_at?: string | null
          user_id?: string | null
        }
        Relationships: []
      }
      shared_runs: {
        Row: {
          activity_type: string | null
          concluded_at: string | null
          created_at: string | null
          distance_m: number | null
          duration_s: number | null
          elevation_gain_m: number | null
          event_id: string | null
          fastest_10k_s: number | null
          fastest_5k_s: number | null
          fastest_half_marathon_s: number | null
          fastest_marathon_s: number | null
          has_track: boolean | null
          id: string | null
          is_dnf: boolean | null
          is_public: boolean | null
          metadata: Json | null
          race_listing_id: string | null
          route_id: string | null
          source: string | null
          started_at: string | null
          user_id: string | null
        }
        Insert: {
          activity_type?: string | null
          concluded_at?: string | null
          created_at?: string | null
          distance_m?: number | null
          duration_s?: number | null
          elevation_gain_m?: number | null
          event_id?: never
          fastest_10k_s?: number | null
          fastest_5k_s?: number | null
          fastest_half_marathon_s?: number | null
          fastest_marathon_s?: number | null
          has_track?: never
          id?: string | null
          is_dnf?: boolean | null
          is_public?: boolean | null
          metadata?: never
          race_listing_id?: string | null
          route_id?: never
          source?: string | null
          started_at?: string | null
          user_id?: string | null
        }
        Update: {
          activity_type?: string | null
          concluded_at?: string | null
          created_at?: string | null
          distance_m?: number | null
          duration_s?: number | null
          elevation_gain_m?: number | null
          event_id?: never
          fastest_10k_s?: number | null
          fastest_5k_s?: number | null
          fastest_half_marathon_s?: number | null
          fastest_marathon_s?: number | null
          has_track?: never
          id?: string | null
          is_dnf?: boolean | null
          is_public?: boolean | null
          metadata?: never
          race_listing_id?: string | null
          route_id?: never
          source?: string | null
          started_at?: string | null
          user_id?: string | null
        }
        Relationships: [
          {
            foreignKeyName: "runs_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "public_race_listings"
            referencedColumns: ["id"]
          },
          {
            foreignKeyName: "runs_race_listing_id_fkey"
            columns: ["race_listing_id"]
            isOneToOne: false
            referencedRelation: "race_listings"
            referencedColumns: ["id"]
          },
        ]
      }
    }
    Functions: {
      _privacy_downsample: {
        Args: { arr: Json; max_out: number }
        Returns: Json
      }
      _run_comment_parent_is_top_level: {
        Args: { parent_id: string }
        Returns: boolean
      }
      accept_group_invite: {
        Args: { p_conversation_id: string }
        Returns: undefined
      }
      accept_message_request: {
        Args: { p_conversation_id: string }
        Returns: undefined
      }
      achievement_tiers_met: {
        Args: { p_user: string }
        Returns: {
          badge_key: string
          rank: number
          source_id: string
          source_kind: string
          tier: string
          value_num: number
        }[]
      }
      add_sets_to_trashed_gym_workout: {
        Args: { p_id: string; p_sets: Json }
        Returns: string
      }
      adjust_water_intake: {
        Args: { p_day: string; p_delta_ml: number; p_request_id: string }
        Returns: number
      }
      admin_decide_segment_effort_appeal: {
        Args: { p_effort_id: string; p_reason: string; p_restore: boolean }
        Returns: string
      }
      admin_dm_report_image_path: {
        Args: { p_report_id: string }
        Returns: string
      }
      admin_hide_target: {
        Args: { p_target_id: string; p_target_kind: string }
        Returns: boolean
      }
      admin_home_coach_engagement_weeks: {
        Args: never
        Returns: {
          active_runners: number
          coached_pct: number
          coached_runners: number
          week_start: string
        }[]
      }
      admin_home_plan_completion_weeks: {
        Args: never
        Returns: {
          completed_days: number
          completed_pct: number
          scheduled_days: number
          week_start: string
        }[]
      }
      admin_near_you_supply: {
        Args: never
        Returns: {
          discoverable_routes: number
          located_public_clubs: number
          open_park_courses: number
          public_upcoming_events: number
          upcoming_verified_races: number
        }[]
      }
      admin_new_account_activation_weeks: {
        Args: never
        Returns: {
          any_action: number
          complete: boolean
          joined_club: number
          new_accounts: number
          recorded_run: number
          rsvped: number
          saved_route: number
          week_start: string
        }[]
      }
      admin_park_alert_activity: { Args: { p_days?: number }; Returns: Json }
      admin_park_alert_open_closures: {
        Args: never
        Returns: {
          flag_id: number
          reopens_on: string
        }[]
      }
      admin_park_nps_alerts: {
        Args: { p_status?: string }
        Returns: {
          alert_id: string
          category: string
          course_name: string
          course_slug: string
          course_status: string
          description: string
          first_seen_at: string
          gone_at: string
          id: number
          last_seen_at: string
          match: string
          matched_text: string
          matched_trail: string
          park_course_id: string
          park_name: string
          park_slug: string
          region_code: string
          review_status: string
          reviewed_at: string
          title: string
          url: string
        }[]
      }
      admin_platform_fee_months: {
        Args: never
        Returns: {
          charge_count: number
          currency: string
          gross_fee_cents: number
          month: string
          net_fee_cents: number
          partially_refunded_count: number
          refund_failed_count: number
          refunded_count: number
          reversed_fee_cents: number
          source: string
        }[]
      }
      admin_platform_fees_by_host: {
        Args: { p_month?: string }
        Returns: {
          charge_count: number
          club_id: string
          club_name: string
          club_slug: string
          currency: string
          gross_fee_cents: number
          host_display_name: string
          host_user_id: string
          net_fee_cents: number
          reversed_fee_cents: number
        }[]
      }
      admin_report_conversation: {
        Args: { p_message_id: string }
        Returns: {
          kind: string
          member_count: number
          title: string
        }[]
      }
      admin_review_park_nps_alert: {
        Args: {
          p_action: string
          p_id: number
          p_note?: string
          p_reopens_on?: string
        }
        Returns: number
      }
      admin_segment_effort: {
        Args: { p_effort_id: string }
        Returns: {
          display_name: string
          effort_id: string
          global_segment_id: string
          run_id: string
          segment_name: string
          started_at: string
          state: string
          state_reason: string
          time_seconds: number
          user_id: string
        }[]
      }
      admin_segment_effort_appeal: {
        Args: { p_effort_id: string }
        Returns: {
          created_at: string
          notes: string
          report_id: string
        }[]
      }
      admin_segment_effort_history: {
        Args: { p_effort_id: string }
        Returns: {
          decided_at: string
          decided_by: string
          decided_by_name: string
          id: number
          new_state: string
          old_state: string
          reason: string
        }[]
      }
      admin_set_park_course_status: {
        Args: { p_course_id: string; p_note?: string; p_status: string }
        Returns: number
      }
      admin_set_segment_effort_state: {
        Args: { p_effort_id: string; p_reason: string; p_state: string }
        Returns: string
      }
      admin_signal_quality_flagged: {
        Args: {
          p_before_computed?: string
          p_before_run_id?: string
          p_detector_version?: number
          p_flag?: string
          p_limit?: number
        }
        Returns: {
          activity_type: string
          computed_at: string
          detector_version: number
          distance_m: number
          duration_s: number
          effort_ids: string[]
          findings: Json
          flags: string[]
          run_id: string
          started_at: string
        }[]
      }
      admin_signal_quality_summary: {
        Args: { p_detector_version?: number }
        Returns: {
          detector_version: number
          flag: string
          flagged: number
          measured: number
          metric: string
          p10: number
          p50: number
          p90: number
          p99: number
          runs: number
        }[]
      }
      admin_unhide_target: {
        Args: { p_target_id: string; p_target_kind: string }
        Returns: boolean
      }
      advance_app_attest_counter: {
        Args: { p_key_id: string; p_sign_count: number; p_user_id: string }
        Returns: boolean
      }
      ai_disclosure_current_version: { Args: never; Returns: number }
      am_i_admin: { Args: never; Returns: boolean }
      answer_change_request: {
        Args: { p_approve: boolean; p_id: string }
        Returns: string
      }
      answer_missed_workouts: {
        Args: { p_changes?: Json; p_plan_id: string; p_workout_ids: string[] }
        Returns: undefined
      }
      app_attest_key: {
        Args: { p_key_id: string; p_user_id: string }
        Returns: {
          environment: string
          public_key: string
          sign_count: number
        }[]
      }
      app_version_policy: {
        Args: { p_platform: string }
        Returns: {
          minimum_version: string
          recommended_version: string
        }[]
      }
      appeal_segment_effort: {
        Args: { p_effort_id: string; p_notes: string }
        Returns: string
      }
      apply_ai_plan_edits: {
        Args: {
          p_include_following: boolean
          p_plan_id: string
          p_today: string
          p_weeks: Json
          p_workouts: Json
        }
        Returns: undefined
      }
      apply_plan_adjustment: {
        Args: {
          p_changes: Json
          p_occurrence_key: string
          p_plan_id: string
          p_trigger: string
          p_week_index: number
        }
        Returns: string
      }
      apply_plan_change_myself: {
        Args: { p_request_id: string; p_today: string }
        Returns: undefined
      }
      apply_workout_adjustments: {
        Args: { p_changes: Json; p_plan_id: string }
        Returns: undefined
      }
      approve_club_verification: {
        Args: { p_note?: string; p_request_id: string }
        Returns: undefined
      }
      approve_event_result: {
        Args: {
          p_approve: boolean
          p_event_id: string
          p_instance_start: string
          p_user_id: string
        }
        Returns: {
          age_grade_pct: number | null
          bib: string | null
          chip_time_s: number | null
          clock_offset_ms: number | null
          course_id: string | null
          created_at: string
          distance_m: number
          duration_s: number
          event_id: string
          finish_at: string | null
          finish_detection: string | null
          finish_method: string | null
          finisher_name: string | null
          finisher_status: string
          gun_time_s: number | null
          id: string
          instance_start: string
          needs_review: boolean
          note: string | null
          organiser_approved: boolean
          organiser_approved_at: string | null
          organiser_approved_by: string | null
          rank: number | null
          run_id: string | null
          start_at: string | null
          start_detection: string | null
          updated_at: string
          user_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "event_results"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      approve_follow_request: {
        Args: { p_requester: string }
        Returns: undefined
      }
      assign_plan_to_athlete: {
        Args: {
          p_athlete_id: string
          p_source_plan_id: string
          p_start_date: string
        }
        Returns: string
      }
      attribute_share_start: {
        Args: { p_id: string; p_kind: string; p_ref: string }
        Returns: boolean
      }
      audience_sharing_enabled: { Args: never; Returns: boolean }
      auto_hide_target: {
        Args: { p_target_id: string; p_target_kind: string }
        Returns: undefined
      }
      award_achievements_for_user: {
        Args: { p_user: string }
        Returns: {
          badge_key: string
          earned_at: string
          id: string
          is_public: boolean
          source_id: string | null
          source_kind: string
          tier: string
          user_id: string
          value_num: number | null
        }[]
        SetofOptions: {
          from: "*"
          to: "achievements"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      block_user: {
        Args: { p_reason?: string; p_target: string }
        Returns: undefined
      }
      browse_public_challenges: {
        Args: { p_limit?: number; p_offset?: number; p_search?: string }
        Returns: {
          activity_type: string
          club_id: string
          created_at: string
          creator_id: string
          description: string
          ends_at: string
          goal_value: number
          id: string
          is_official: boolean
          is_public: boolean
          metric: string
          participant_count: number
          scope: string
          starts_at: string
          title: string
        }[]
      }
      can_cancel_event_occurrence: {
        Args: { p_event_id: string }
        Returns: boolean
      }
      can_steward_event_photos: {
        Args: { p_event_id: string }
        Returns: boolean
      }
      challenge_invite_links_enabled: { Args: never; Returns: boolean }
      challenge_invite_preview: {
        Args: { p_token: string }
        Returns: {
          activity_type: string
          creator_id: string
          creator_name: string
          description: string
          ends_at: string
          goal_value: number
          id: string
          is_public: boolean
          joined: boolean
          metric: string
          participant_count: number
          scope: string
          starts_at: string
          title: string
        }[]
      }
      challenge_leaderboard: {
        Args: { p_by_team?: boolean; p_challenge_id: string }
        Returns: {
          display_name: string
          rank: number
          team_club_id: string
          user_id: string
          value: number
        }[]
      }
      change_plan_race_date: {
        Args: {
          p_drop_week_ids?: string[]
          p_insert_at?: number
          p_insert_count?: number
          p_plan_id: string
          p_race_date: string
          p_race_workout_id?: string
          p_repeat_week_id?: string
          p_today: string
        }
        Returns: undefined
      }
      check_rate_limit: {
        Args: {
          p_bucket: string
          p_max: number
          p_user_id: string
          p_window_seconds: number
        }
        Returns: {
          allowed: boolean
          retry_after_seconds: number
        }[]
      }
      check_rate_limit_tiered: {
        Args: {
          p_bucket: string
          p_free_max: number
          p_pro_max: number
          p_user_id: string
          p_window_seconds: number
        }
        Returns: {
          allowed: boolean
          retry_after_seconds: number
          tier: string
        }[]
      }
      claim_event_result: {
        Args: { p_result_id: string }
        Returns: {
          claimant_id: string
          created_at: string
          decided_at: string | null
          decided_by: string | null
          id: string
          result_id: string
          status: string
        }
        SetofOptions: {
          from: "*"
          to: "event_result_claims"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      claim_next_job: {
        Args: { kind_filter?: string; worker_id: string }
        Returns: {
          attempts: number
          id: number
          kind: string
          payload: Json
        }[]
      }
      claim_park_course_effort: {
        Args: { p_effort_id: string }
        Returns: string
      }
      claim_policy_notice_email: {
        Args: { p_notice_key: string; p_user_id: string }
        Returns: Json
      }
      claim_race_listing: {
        Args: { p_club_id: string; p_listing_id: string }
        Returns: undefined
      }
      cleanup_account_deletion_receipts: { Args: never; Returns: undefined }
      cleanup_deletion_audit_log: { Args: never; Returns: undefined }
      cleanup_stale_export_blobs: { Args: never; Returns: number }
      cleanup_stale_live_run_pings: { Args: never; Returns: number }
      cleanup_stale_race_pings: { Args: never; Returns: number }
      cleanup_stale_rate_limits: { Args: never; Returns: number }
      cleanup_stale_user_coach_usage: { Args: never; Returns: number }
      clear_device_token: { Args: { p_token: string }; Returns: undefined }
      clear_discoverable_area: { Args: never; Returns: undefined }
      clear_my_unsubscribe_suppression: { Args: never; Returns: number }
      clear_push_subscription: {
        Args: { p_device_id: string; p_user_id: string }
        Returns: undefined
      }
      clear_saved_place: { Args: never; Returns: undefined }
      clear_unseen_route_coverage: {
        Args: { p_run_id: string }
        Returns: boolean
      }
      clip_route_for_viewer: { Args: { p_route_id: string }; Returns: Json }
      clip_track_for_user: {
        Args: { points: Json; target_user_id: string }
        Returns: Json
      }
      clone_gym_routine_template: {
        Args: { p_template_id: string }
        Returns: string
      }
      clone_plan_template: {
        Args: {
          new_start_date: string
          p_overlap?: string
          template_id: string
        }
        Returns: string
      }
      clone_public_plan: {
        Args: {
          new_start_date: string
          p_overlap?: string
          template_id: string
        }
        Returns: string
      }
      clone_session_template: { Args: { template_id: string }; Returns: string }
      close_park_courses_for_alerts: {
        Args: { p_closes: Json; p_park_id: string }
        Returns: {
          closed: number
          would_close: number
        }[]
      }
      club_logo_orphan_paths: { Args: { p_limit?: number }; Returns: string[] }
      club_verification_audit_log: {
        Args: { p_club_id: string }
        Returns: {
          action: string
          actor_name: string
          club_name: string
          created_at: string
          detail: string
          id: number
          request_id: string
        }[]
      }
      club_verification_queue: {
        Args: { p_view?: string }
        Returns: {
          check_failures: number
          close_reason: string
          closed_at: string
          club_id: string
          club_is_public: boolean
          club_is_verified: boolean
          club_name: string
          club_slug: string
          club_website_url: string
          created_at: string
          decided_at: string
          decision_reason: string
          domain: string
          last_checked_at: string
          member_count: number
          note: string
          organisation: string
          owner_name: string
          proof_detail: string
          proof_method: string
          proof_verified_at: string
          request_id: string
          status: string
        }[]
      }
      club_verifications_due_for_recheck: {
        Args: { p_limit?: number }
        Returns: {
          domain: string
          id: string
          token: string
        }[]
      }
      clubless_group_runs_enabled: { Args: never; Returns: boolean }
      clubs_in_bbox: {
        Args: {
          p_limit?: number
          p_max_lat: number
          p_max_lng: number
          p_min_lat: number
          p_min_lng: number
        }
        Returns: {
          avatar_url: string
          id: string
          is_verified: boolean
          lat: number
          lng: number
          location_label: string
          member_count: number
          name: string
          slug: string
        }[]
      }
      coach_assist_consent_current_version: { Args: never; Returns: number }
      coach_roster_summary: {
        Args: never
        Returns: {
          active_plan_id: string
          athlete_id: string
          athlete_today: string
          avatar_url: string
          display_name: string
          distance_7d_m: number
          easy_hr_drift_pct: number
          last_run_at: string
          load_acute: number
          load_chronic: number
          plan_completion_pct: number
          recent_workouts: Json
          runs_7d: number
        }[]
      }
      coach_run_map_enabled: { Args: never; Returns: boolean }
      coach_share_enabled: { Args: never; Returns: boolean }
      confirm_age_and_terms: {
        Args: { p_preferred_unit?: string }
        Returns: undefined
      }
      confirm_club_verification_email: {
        Args: { p_token: string }
        Returns: {
          club_name: string
          club_slug: string
          outcome: string
        }[]
      }
      confirm_safety_contact: {
        Args: { p_id: string; p_sms_opt_in?: boolean }
        Returns: boolean
      }
      confirm_safety_contact_by_token: {
        Args: { p_sms_opt_in?: boolean; p_token: string }
        Returns: boolean
      }
      connector_age_state: { Args: never; Returns: string }
      connector_request_app_level: {
        Args: { p_authorization_id: string }
        Returns: string
      }
      connector_request_app_name: {
        Args: { p_authorization_id: string }
        Returns: string
      }
      course_line_survey_source: {
        Args: { p_course_id: string }
        Returns: Json
      }
      create_dm_image_upload: {
        Args: never
        Returns: {
          id: string
          upload_path: string
        }[]
      }
      create_group_conversation: {
        Args: { p_invitees: string[]; p_title: string }
        Returns: string
      }
      create_gym_workout: {
        Args: { p_save_id: string; p_sets: Json; p_workout: Json }
        Returns: Json
      }
      create_live_overlay_token: { Args: never; Returns: string }
      create_training_plan: {
        Args: {
          p_confirmed?: boolean
          p_overlap?: string
          p_plan: Json
          p_weeks: Json
        }
        Returns: string
      }
      cron_schedule_status: { Args: { p_jobname: string }; Returns: Json }
      decide_event_result_claim: {
        Args: { p_approve: boolean; p_claim_id: string }
        Returns: {
          claimant_id: string
          created_at: string
          decided_at: string | null
          decided_by: string | null
          id: string
          result_id: string
          status: string
        }
        SetofOptions: {
          from: "*"
          to: "event_result_claims"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      decide_plan_change: {
        Args: {
          p_approve: boolean
          p_note?: string
          p_race?: boolean
          p_request_id: string
          p_today: string
          p_week_ids?: string[]
          p_workout_ids?: string[]
        }
        Returns: undefined
      }
      decline_group_invite: {
        Args: { p_conversation_id: string }
        Returns: undefined
      }
      decline_message_request: {
        Args: {
          p_block?: boolean
          p_conversation_id: string
          p_through_message_id: string
        }
        Returns: undefined
      }
      decline_safety_contact: { Args: { p_id: string }; Returns: boolean }
      defer_job: {
        Args: { delay_seconds: number; err?: string; job_id: number }
        Returns: string
      }
      delete_course_alert: { Args: { p_alert_id: string }; Returns: undefined }
      delete_for_good: {
        Args: { p_id: string; p_kind: string }
        Returns: boolean
      }
      delete_notifications: { Args: { p_ids: string[] }; Returns: number }
      delete_run_for_good: {
        Args: { p_expected_updated_at?: string; p_id: string }
        Returns: string
      }
      delete_user_integration_secrets: {
        Args: { p_user_id: string }
        Returns: number
      }
      delete_user_provider_secrets: {
        Args: { p_provider: string; p_user_id: string }
        Returns: number
      }
      discard_gym_session: { Args: { p_id: string }; Returns: string }
      discard_plan_change_draft: {
        Args: { p_draft_id: string }
        Returns: undefined
      }
      discard_training_plan_draft: {
        Args: { p_draft_id: string }
        Returns: undefined
      }
      disconnect_deauthorized_athlete: {
        Args: {
          p_event_time: number
          p_external_id: string
          p_provider: string
          p_refused_updated_at?: string
          p_refused_user_id?: string
        }
        Returns: {
          outcome: string
          updated_at: string
          user_id: string
        }[]
      }
      disconnect_integration: {
        Args: {
          p_provider: string
          p_revoke: string
          p_seen_updated_at: string
          p_user_id: string
        }
        Returns: string
      }
      discoverable_routes_in_bbox: {
        Args: {
          p_dist_max?: number[]
          p_dist_min?: number[]
          p_filter?: string
          p_limit?: number
          p_max_lat: number
          p_max_lng: number
          p_min_lat: number
          p_min_lng: number
        }
        Returns: {
          distance_m: number
          elevation_m: number
          id: string
          is_featured: boolean
          is_official: boolean
          lat: number
          lng: number
          name: string
          run_count: number
          slug: string
          surface: string
        }[]
      }
      discoverable_runners_near: {
        Args: { p_limit?: number; p_radius_m?: number }
        Returns: {
          avatar_url: string
          bucket: number
          display_name: string
          id: string
        }[]
      }
      dismiss_plan_workout_link: {
        Args: { p_run_id: string; p_workout_id: string }
        Returns: undefined
      }
      dm_image_orphan_paths: {
        Args: { p_limit?: number; p_paths?: string[] }
        Returns: string[]
      }
      dm_images_enabled: { Args: never; Returns: boolean }
      dm_threads: {
        Args: never
        Returns: {
          archived: boolean
          conversation_id: string
          deleted_partner_key: string
          kind: string
          last_at: string
          last_body: string
          last_from_me: boolean
          last_image: boolean
          last_kind: string
          last_unsent: boolean
          marked_unread: boolean
          member_count: number
          membership_state: string
          muted: boolean
          partner_id: string
          request: boolean
          title: string
          unread: number
        }[]
      }
      drop_parked_integration_tokens: {
        Args: { p_provider: string; p_user_id: string }
        Returns: boolean
      }
      duplicate_plan_week: {
        Args: { p_plan_id: string; p_week_index: number }
        Returns: string
      }
      edit_direct_message: {
        Args: { p_body: string; p_message_id: string }
        Returns: {
          body: string | null
          coach_message_id: string | null
          conversation_id: string
          created_at: string
          deleted_partner_key: string | null
          edited_at: string | null
          id: string
          image_id: string | null
          is_group: boolean
          kind: string
          original_body: string | null
          read_at: string | null
          recipient_id: string | null
          route_id: string | null
          seen_at: string | null
          sender_id: string
          unsent_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "direct_messages"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      end_coach_link: { Args: { p_id: string }; Returns: boolean }
      enforce_create_rate_limit: {
        Args: {
          p_bucket: string
          p_max: number
          p_user_id: string
          p_window_seconds: number
        }
        Returns: undefined
      }
      enqueue_club_logo_orphan_sweep: { Args: never; Returns: undefined }
      enqueue_course_line_surveys: { Args: never; Returns: number }
      enqueue_data_export: {
        Args: { p_format: string; p_user_id: string }
        Returns: {
          created_at: string
          format: string
          id: string
          reused: boolean
          status: string
        }[]
      }
      enqueue_event_reminders: { Args: never; Returns: undefined }
      enqueue_export_blob_reap: { Args: never; Returns: undefined }
      enqueue_lifecycle_drip: { Args: never; Returns: number }
      enqueue_park_course_month_notices: {
        Args: { p_now?: string }
        Returns: number
      }
      enqueue_route_coverage: {
        Args: { p_after_run_id?: string; p_route_id: string }
        Returns: number
      }
      enqueue_route_photo_orphan_sweep: { Args: never; Returns: undefined }
      enqueue_run_climb_backfill: {
        Args: { p_after?: string }
        Returns: boolean
      }
      enqueue_run_coverage: { Args: { p_run_id: string }; Returns: number }
      enqueue_run_motion_backfill: {
        Args: { p_after?: string }
        Returns: boolean
      }
      enqueue_run_rematch: { Args: { p_run_id: string }; Returns: Json }
      enqueue_safety_overdue_emails: { Args: never; Returns: undefined }
      enqueue_segment_backfill: {
        Args: { p_after_run_id?: string; p_segment_id: string }
        Returns: number
      }
      enqueue_weekly_digests: { Args: never; Returns: number }
      enqueue_workout_reminders: { Args: { p_now?: string }; Returns: number }
      ensure_race_session: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: boolean
      }
      escalate_run_off_route: { Args: { p_run_id: string }; Returns: boolean }
      event_checkout_refused_by_block: {
        Args: { p_buyer_id: string; p_event_id: string; p_instance: string }
        Returns: boolean
      }
      event_course_times: {
        Args: { p_event_id: string; p_instance: string; p_limit?: number }
        Returns: {
          effort_id: string
          run_id: string
          started_at: string
          time_seconds: number
          user_id: string
        }[]
      }
      event_date_kept_payments: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: string[]
      }
      event_date_refund_state: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: string
      }
      event_distance_m: { Args: { p_event_id: string }; Returns: number }
      event_gallery_photos: {
        Args: { p_event_id: string; p_instance: string; p_limit?: number }
        Returns: {
          caption: string
          created_at: string
          event_id: string
          event_instance_start: string
          hidden_at: string
          id: string
          owner_id: string
          position_idx: number
          storage_path: string
          thumb_512_path: string
        }[]
      }
      event_is_athletic: { Args: { target_event: string }; Returns: boolean }
      event_next_instance_going_counts: {
        Args: { p_event_ids: string[]; p_next_starts: string[] }
        Returns: {
          event_id: string
          going_count: number
        }[]
      }
      event_occurrence_exists: {
        Args: { p_event_id: string; p_instance: string }
        Returns: boolean
      }
      event_orders_owed_refund: {
        Args: { p_limit: number }
        Returns: {
          id: string
          status: string
          stripe_payment_intent_id: string
        }[]
      }
      event_place_open: {
        Args: {
          p_buyer_id: string
          p_event_id: string
          p_instance_start: string
        }
        Returns: boolean
      }
      event_refund_marks: {
        Args: { p_event_id: string }
        Returns: {
          erased_dropped: number
          erased_owed: number
          instance_start: string
          other_returned: number
          second_owed: number
          settled_order_ids: string[]
        }[]
      }
      exercise_demos_enabled: { Args: never; Returns: boolean }
      exercise_fold_case: { Args: { p_name: string }; Returns: string }
      expire_stale_export_jobs: { Args: never; Returns: number }
      explore_nearest: {
        Args: {
          p_dist_max?: number
          p_dist_min?: number
          p_filter?: string
          p_lat: number
          p_layers?: string[]
          p_lng: number
        }
        Returns: {
          distance_m: number
          id: string
          lat: number
          layer: string
          lng: number
          name: string
        }[]
      }
      export_connected_app_entries: {
        Args: { p_user_id: string }
        Returns: {
          client_id: string
          created_at: string
          item_id: string
          kind: string
          removed_at: string
          restored_at: string
        }[]
      }
      export_connected_app_food_deletions: {
        Args: { p_user_id: string }
        Returns: {
          deleted_at: string
          entry: Json
          entry_id: string
          product_ref: string
        }[]
      }
      export_connected_apps: {
        Args: { p_user_id: string }
        Returns: {
          change_level: string
          change_level_set_at: string
          client_id: string
          client_name: string
          consent_page_approved_at: string
          consent_page_version: number
          granted_at: string
          id: string
          revoked_at: string
          run_notes_allowed: boolean
          run_notes_set_at: string
          scopes: string
        }[]
      }
      export_deleted_strava_runs: {
        Args: { p_user_id: string }
        Returns: {
          activity_id: number
          deleted_on_strava_at: string
          run_id: string
        }[]
      }
      export_followed_strava_activities: {
        Args: { p_user_id: string }
        Returns: {
          activity_id: number
          activity_type: string
          deleted_on_strava_at: string
          distance_m: number
          duration_s: number
          erase_after: string
          imported_at: string
          kept_at: string
          name: string
          started_at: string
        }[]
      }
      export_former_strava_links: {
        Args: { p_user_id: string }
        Returns: {
          athlete_id: number
          ended_at: string
          read_all: boolean
        }[]
      }
      export_held_strava_activities: {
        Args: { p_user_id: string }
        Returns: {
          gear_ids: string[]
          held_at: string
          kind: string
          run: Json
          run_id: string
        }[]
      }
      export_job_counts: {
        Args: { p_user_id: string }
        Returns: {
          count: number
          kind: string
        }[]
      }
      export_live_overlay_settings: {
        Args: { p_user_id: string }
        Returns: {
          created_at: string
          delay_s: number
          show_heart_rate: boolean
          show_map: boolean
          updated_at: string
        }[]
      }
      export_retention_overrun: { Args: { p_grace?: string }; Returns: Json }
      export_share_link_arrivals: {
        Args: { p_user_id: string }
        Returns: {
          created_at: string
          item_id: string
          kind: string
        }[]
      }
      export_share_link_code: {
        Args: { p_user_id: string }
        Returns: {
          code: string
          created_at: string
        }[]
      }
      export_share_link_visits: {
        Args: { p_user_id: string }
        Returns: {
          bot_visits: number
          day: string
          entity_id: string
          kind: string
          ref_visits: number
          signups: number
          visits: number
        }[]
      }
      export_signup_source: {
        Args: { p_user_id: string }
        Returns: {
          campaign: string
          created_at: string
          medium: string
          referrer_host: string
          source: string
        }[]
      }
      export_withheld_run_hr: {
        Args: { p_user_id: string }
        Returns: {
          hr: Json
          hr_series_url: string
          run_id: string
          withheld_at: string
        }[]
      }
      fetch_checkpoint_crossings_for_organiser: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: {
          bib: string | null
          body_weight_kg: number | null
          body_weight_pct: number | null
          checkpoint_id: string
          event_id: string
          id: string
          in_time: string | null
          instance_start: string
          medical_hold: boolean
          medical_note: string | null
          out_time: string | null
          recorded_at: string
          recorded_by: string | null
          runner_name: string | null
          updated_at: string
          user_id: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "checkpoint_crossings"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      fetch_pending_reports: {
        Args: never
        Returns: {
          land_manager_since: string
          latest_at: string
          organiser_clubs: Json
          organiser_dispute: boolean
          page_id: string
          reasons: Json
          rename_deadline_at: string
          report_count: number
          reporter_count: number
          rights_holder_since: string
          shadow_hidden: boolean
          target_id: string
          target_kind: string
        }[]
      }
      fetch_reports_for_target: {
        Args: { p_target_id: string; p_target_kind: string }
        Returns: {
          contact_email: string
          created_at: string
          id: string
          legal_hold: boolean
          notes: string
          organiser_club_id: string
          organiser_club_name: string
          organiser_club_slug: string
          organiser_club_verified: boolean
          purge_after: string
          reason: string
          reporter_id: string
          resolution: string
          reviewed_at: string
          reviewed_by: string
          signed_out: boolean
          snapshot_author_id: string
          snapshot_body: string
          snapshot_original_body: string
          snapshot_sent_at: string
          status: string
        }[]
      }
      fetch_resolved_reports: {
        Args: { p_limit?: number }
        Returns: {
          held_count: number
          last_reviewed_at: string
          next_purge_after: string
          page_id: string
          report_count: number
          shadow_hidden: boolean
          target_id: string
          target_kind: string
        }[]
      }
      file_event_result: { Args: { p_result: Json }; Returns: undefined }
      find_backlogged_jobs: {
        Args: { p_queued_after?: string }
        Returns: {
          age: string
          attempts: number
          id: number
          kind: string
          scheduled_at: string
        }[]
      }
      find_failed_jobs: {
        Args: { p_failed_within?: string }
        Returns: {
          age: string
          attempts: number
          finished_at: string
          id: number
          kind: string
          last_error: string
        }[]
      }
      find_stuck_jobs: {
        Args: { p_stuck_after?: string }
        Returns: {
          age: string
          attempts: number
          id: number
          kind: string
          locked_at: string
          locked_by: string
        }[]
      }
      finish_job: {
        Args: { err?: string; job_id: number; result_status: string }
        Returns: undefined
      }
      finish_policy_notice_email: {
        Args: {
          p_error?: string
          p_notice_key: string
          p_outcome: string
          p_user_id: string
        }
        Returns: undefined
      }
      flag_segment_effort: {
        Args: { p_effort_id: string; p_notes: string }
        Returns: string
      }
      follows_strava_activity: {
        Args: { p_activity_id: number; p_user_id: string }
        Returns: boolean
      }
      fundraiser_anchor_visible: {
        Args: { p_event_id: string; p_run_id: string }
        Returns: boolean
      }
      fundraiser_feed: {
        Args: { p_fundraiser_id: string; p_limit?: number }
        Returns: {
          amount_cents: number
          currency: string
          display_name: string
          is_anonymous: boolean
          message: string
          paid_at: string
        }[]
      }
      fundraiser_totals: {
        Args: { p_fundraiser_id: string }
        Returns: {
          currency: string
          donor_count: number
          goal_cents: number
          raised_cents: number
        }[]
      }
      get_apple_refresh_token: {
        Args: { p_user_id: string }
        Returns: {
          client_id: string
          refresh_token: string
        }[]
      }
      get_challenge_invite_token: {
        Args: { p_challenge_id: string }
        Returns: string
      }
      get_club_invite_token: { Args: { target_club: string }; Returns: string }
      get_coach_usage: { Args: { p_user_id: string }; Returns: number }
      get_event_meet_point: {
        Args: { p_event_id: string }
        Returns: {
          meet_lat: number
          meet_lng: number
        }[]
      }
      get_integration_tokens: {
        Args: { p_provider: string; p_user_id: string }
        Returns: {
          access_token: string
          refresh_token: string
          token_expiry: string
        }[]
      }
      get_live_overlay: {
        Args: never
        Returns: {
          created_at: string
          delay_s: number
          heart_rate_consent: boolean
          show_heart_rate: boolean
          show_map: boolean
          token: string
        }[]
      }
      get_my_profile: {
        Args: never
        Returns: {
          age_confirmed_at: string | null
          ai_disclosure_version: number | null
          avatar_url: string | null
          billing_issue_at: string | null
          coach_consent_at: string | null
          created_at: string | null
          date_of_birth: string | null
          display_name: string | null
          gender: string | null
          handle: string | null
          health_data_consent_at: string | null
          height_cm: number | null
          id: string
          onboarded_at: string | null
          parkrun_number: string | null
          preferred_unit: string | null
          profile_private: boolean
          shadow_hidden: boolean
          subscription_at: string | null
          subscription_tier: string | null
          terms_accepted_at: string | null
          tier_updated_event_ts: number | null
        }[]
        SetofOptions: {
          from: "*"
          to: "user_profiles"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      get_run_park_course_attempts: {
        Args: { p_run_id: string }
        Returns: {
          checkpoint_count: number
          course_m: number
          course_name: string
          course_slug: string
          missed_checkpoint: number
          outcome: string
          park_course_id: string
          park_name: string
          park_slug: string
          progress_m: number
          region_code: string
        }[]
      }
      global_segment_board_standing: {
        Args: {
          p_age_band?: string
          p_gender?: string
          p_month?: number
          p_season?: number
          p_segment_id: string
        }
        Returns: {
          leader_seconds: number
          my_rank: number
          my_seconds: number
          my_verified: boolean
        }[]
      }
      global_segment_completions: {
        Args: {
          p_limit?: number
          p_month?: number
          p_season?: number
          p_segment_id: string
        }
        Returns: {
          avatar_url: string
          completions: number
          display_name: string
          last_completed_at: string
          user_id: string
        }[]
      }
      global_segment_effort_ranks: {
        Args: { p_run_id: string }
        Returns: {
          effort_id: string
          rank: number
        }[]
      }
      global_segment_leaderboard: {
        Args: {
          p_age_band?: string
          p_club_id?: string
          p_gender?: string
          p_limit?: number
          p_month?: number
          p_season?: number
          p_segment_id: string
          p_verified_only?: boolean
        }
        Returns: {
          age: number
          avatar_url: string
          display_name: string
          effort_id: string
          gender: string
          run_id: string
          started_at: string
          time_seconds: number
          user_id: string
          verified: boolean
        }[]
      }
      global_segments_held_by_run: {
        Args: { p_run_id: string }
        Returns: {
          country_code: string | null
          created_at: string
          created_by: string | null
          description: string | null
          distance_m: number
          elevation_m: number | null
          end_gate_bearing_deg: number | null
          end_gate_half_width_m: number | null
          end_gate_lat: number | null
          end_gate_lng: number | null
          end_gate_source: string | null
          id: string
          is_active: boolean
          name: string
          preview: Json | null
          region: string | null
          start_gate_bearing_deg: number | null
          start_gate_half_width_m: number | null
          start_gate_lat: number | null
          start_gate_lng: number | null
          start_gate_source: string | null
          surface: string
          waypoints: Json
        }[]
        SetofOptions: {
          from: "*"
          to: "global_segments"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      global_segments_in_bbox: {
        Args: {
          p_limit?: number
          p_max_lat: number
          p_max_lng: number
          p_min_lat: number
          p_min_lng: number
          p_pad_m?: number
        }
        Returns: {
          country_code: string | null
          created_at: string
          created_by: string | null
          description: string | null
          distance_m: number
          elevation_m: number | null
          end_gate_bearing_deg: number | null
          end_gate_half_width_m: number | null
          end_gate_lat: number | null
          end_gate_lng: number | null
          end_gate_source: string | null
          id: string
          is_active: boolean
          name: string
          preview: Json | null
          region: string | null
          start_gate_bearing_deg: number | null
          start_gate_half_width_m: number | null
          start_gate_lat: number | null
          start_gate_lng: number | null
          start_gate_source: string | null
          surface: string
          waypoints: Json
        }[]
        SetofOptions: {
          from: "*"
          to: "global_segments"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      grant_health_data_consent: { Args: never; Returns: string }
      group_blocked_placeholders: {
        Args: { p_conversation_id: string; p_since?: string }
        Returns: {
          created_at: string
          id: string
        }[]
      }
      group_invites: {
        Args: never
        Returns: {
          conversation_id: string
          invited_at: string
          invited_by: string
          member_count: number
          title: string
        }[]
      }
      group_members: {
        Args: { p_conversation_id: string }
        Returns: {
          invited_at: string
          joined_at: string
          membership_state: string
          role: string
          user_id: string
        }[]
      }
      group_messages_enabled: { Args: never; Returns: boolean }
      gym_exercise_names: {
        Args: never
        Returns: {
          exercise_name: string
          uses: number
        }[]
      }
      gym_exercise_records: {
        Args: never
        Returns: {
          best_est_1rm_kg: number
          best_volume_kg: number
          exercise_name: string
          heaviest_weight_kg: number
          heaviest_weight_reps: number
          last_performed_at: string
          session_count: number
        }[]
      }
      gym_exercise_set_history: {
        Args: { p_name: string }
        Returns: {
          duration_s: number
          exercise_name: string
          reps: number
          rpe: number
          set_type: string
          started_at: string
          weight_kg: number
          workout_id: string
        }[]
      }
      gym_exercise_set_history_batch: {
        Args: { p_names: string[] }
        Returns: {
          duration_s: number
          exercise_name: string
          normalised_name: string
          reps: number
          rpe: number
          set_type: string
          started_at: string
          weight_kg: number
          workout_id: string
        }[]
      }
      gym_exercise_sets: {
        Args: { p_names: string[] }
        Returns: {
          duration_s: number
          exercise_name: string
          normalised_name: string
          reps: number
          rpe: number
          set_id: string
          set_type: string
          started_at: string
          weight_kg: number
          workout_id: string
        }[]
      }
      gym_has_weighted_sets: { Args: never; Returns: boolean }
      gym_routine_history: {
        Args: { p_recent_limit?: number; p_routine_id: string }
        Returns: {
          completed_count: number
          graded_count: number
          last_performed_at: string
          recent_sessions: Json
          session_count: number
        }[]
      }
      gym_workout_summaries: {
        Args: { p_limit?: number }
        Returns: {
          exercise_count: number
          is_pr: boolean
          workout_id: string
        }[]
      }
      happening_near: {
        Args: { p_lat: number; p_lng: number; p_radius_m?: number }
        Returns: {
          details: Json
          distance_m: number
          fallback: boolean
          id: string
          kind: string
          lat: number
          lng: number
          name: string
          search_radius_m: number
          starts_at: string
          widened: boolean
        }[]
      }
      has_health_data_consent: { Args: never; Returns: boolean }
      head_to_head: {
        Args: {
          p_activity_type?: string
          p_friend_id?: string
          p_kind: string
          p_target_id: string
        }
        Returns: {
          friend_avatar_url: string
          friend_display_name: string
          friend_handle: string
          friend_id: string
          friend_run_id: string
          friend_seconds: number
          friend_started_at: string
          my_run_id: string
          my_seconds: number
          my_started_at: string
          target_name: string
        }[]
      }
      health_data_consented: { Args: { p_user_id: string }; Returns: boolean }
      heatmap_points_in_bbox: {
        Args: {
          p_max_lat: number
          p_max_lng: number
          p_max_points?: number
          p_min_lat: number
          p_min_lng: number
        }
        Returns: {
          lat: number
          lng: number
        }[]
      }
      hide_conversation: {
        Args: { p_conversation_id: string; p_through_message_id: string }
        Returns: undefined
      }
      hold_connector_read_only: {
        Args: { p_authorization_id: string }
        Returns: undefined
      }
      host_can_take_payment: { Args: { p_user_id: string }; Returns: boolean }
      host_earnings_summary: {
        Args: never
        Returns: {
          club_id: string
          currency: string
          event_id: string
          event_title: string
          gross_cents: number
          instance_start: string
          local_month: string
          net_cents: number
          partial_refunds_unrecorded: number
          partially_refunded_orders: number
          platform_fee_cents: number
          refund_failed_orders: number
          refunded_cents: number
          refunded_orders: number
          registrations: number
          timezone: string
          unsettled_cents: number
        }[]
      }
      hr_prescription_enabled: { Args: never; Returns: boolean }
      import_device_water: { Args: { p_days: Json }; Returns: number }
      increment_coach_usage: { Args: { p_user_id: string }; Returns: number }
      insert_strava_run: {
        Args: {
          p_run: Json
          p_seen?: string[]
          p_tolerance_s: number
          p_with_deleted?: boolean
        }
        Returns: {
          deleted: boolean
          distance_m: number
          duration_s: number
          id: string
          inserted: boolean
          source: string
          started_at: string
        }[]
      }
      invite_to_group: {
        Args: { p_conversation_id: string; p_invitees: string[] }
        Returns: number
      }
      invoke_club_verification_recheck: { Args: never; Returns: number }
      invoke_event_refund_sweep: { Args: never; Returns: number }
      invoke_park_closures_sweep: { Args: never; Returns: number }
      invoke_race_listings_sweep: { Args: never; Returns: number }
      is_blocked_either_way: {
        Args: { a: string; b: string }
        Returns: boolean
      }
      is_challenge_visible: {
        Args: { target_challenge: string }
        Returns: boolean
      }
      is_event_visible: { Args: { p_event_id: string }; Returns: boolean }
      is_official:
        | {
            Args: { c: Database["public"]["Tables"]["challenges"]["Row"] }
            Returns: boolean
          }
        | {
            Args: { g: Database["public"]["Tables"]["gym_routines"]["Row"] }
            Returns: boolean
          }
        | {
            Args: { p: Database["public"]["Tables"]["training_plans"]["Row"] }
            Returns: boolean
          }
        | {
            Args: { r: Database["public"]["Tables"]["routes"]["Row"] }
            Returns: boolean
          }
        | {
            Args: { s: Database["public"]["Tables"]["session_plans"]["Row"] }
            Returns: boolean
          }
      is_pro: { Args: never; Returns: boolean }
      is_public_club_by_id: { Args: { p_club_id: string }; Returns: boolean }
      is_public_event_by_id: { Args: { p_event_id: string }; Returns: boolean }
      is_public_route_by_id: { Args: { p_route_id: string }; Returns: boolean }
      job_scheduled_at_for_user: {
        Args: { p_user_id: string }
        Returns: string
      }
      jobs_backlog_summary: { Args: { p_queued_after?: string }; Returns: Json }
      jobs_failed_summary: { Args: { p_failed_within?: string }; Returns: Json }
      jobs_stuck_summary: { Args: { p_stuck_after?: string }; Returns: Json }
      join_challenge_by_token: { Args: { p_token: string }; Returns: string }
      join_club_by_token: {
        Args: { activity_waiver_ack?: boolean; token: string }
        Returns: string
      }
      latest_fitness_snapshot: {
        Args: never
        Returns: {
          acute_load: number | null
          chronic_load: number | null
          computed_at: string
          created_at: string
          id: string
          notes: string | null
          qualifying_run_count: number
          snapshot_day: string | null
          source: string
          training_stress_bal: number | null
          user_id: string
          vdot: number | null
          vo2_max: number | null
        }
        SetofOptions: {
          from: "*"
          to: "fitness_snapshots"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      latest_race_pings: {
        Args: {
          p_after?: string
          p_event_id: string
          p_instance_start: string
          p_limit?: number
        }
        Returns: {
          at: string
          bpm: number | null
          coarse: boolean
          distance_m: number | null
          elapsed_s: number | null
          event_id: string
          id: number
          instance_start: string
          lat: number
          lng: number
          received_at: string | null
          since_start_line_s: number | null
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "race_pings"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      leave_conversation: {
        Args: { p_conversation_id: string }
        Returns: undefined
      }
      link_race_course: {
        Args: { p_listing_id: string; p_route_id: string; p_source?: string }
        Returns: undefined
      }
      link_strava_gear: {
        Args: {
          p_brand?: string
          p_model?: string
          p_name?: string
          p_retired?: boolean
          p_run_id: string
          p_strava_gear_id: string
        }
        Returns: boolean
      }
      list_change_requests: {
        Args: never
        Returns: {
          action: string
          after: Json
          answered_in: string
          app_name: string
          before: Json
          created_at: string
          expires_at: string
          id: string
          item_date: string
          item_id: string
          item_kind: string
          item_name: string
          status: string
        }[]
      }
      list_connector_levels: {
        Args: never
        Returns: {
          client_id: string
          level: string
          page_is_current: boolean
          page_version: number
        }[]
      }
      list_connector_run_notes: {
        Args: never
        Returns: {
          client_id: string
          run_notes_allowed: boolean
        }[]
      }
      list_deleted_items: {
        Args: { p_before?: string; p_limit?: number }
        Returns: {
          deleted_at: string
          distance_m: number
          duration_s: number
          expires_at: string
          gone_on_strava: boolean
          item_date: string
          item_id: string
          item_kind: string
          name: string
        }[]
      }
      live_heart_rate_shared: { Args: { p_user_id: string }; Returns: boolean }
      live_overlay_enabled: { Args: never; Returns: boolean }
      live_overlay_feed: {
        Args: { p_since?: string; p_token: string }
        Returns: {
          at: string
          bpm: number
          distance_m: number
          elapsed_s: number
          lat: number
          lng: number
        }[]
      }
      map_match_track_source: {
        Args: { p_run_id: string }
        Returns: {
          track_url: string
          track_version: string
        }[]
      }
      mark_attendance: {
        Args: {
          p_attendance: string
          p_event_id: string
          p_instance_start: string
          p_user_id: string
        }
        Returns: undefined
      }
      mark_conversation_read: {
        Args: { p_conversation_id: string; p_through_message_id: string }
        Returns: undefined
      }
      mark_direct_messages_read: {
        Args: { p_partner_id: string; p_through_message_id: string }
        Returns: number
      }
      mark_run_track_same_samples: {
        Args: { p_from_version: string; p_run_id: string }
        Returns: undefined
      }
      mcp_add_gear: { Args: { payload: Json }; Returns: Json }
      mcp_add_water: { Args: { payload: Json }; Returns: Json }
      mcp_answer_change_request: {
        Args: { p_approve: boolean; p_id: string }
        Returns: Json
      }
      mcp_badges_and_streaks: { Args: never; Returns: Json }
      mcp_challenges: { Args: never; Returns: Json }
      mcp_change_question: { Args: { p_id: string }; Returns: Json }
      mcp_change_request_status: { Args: { p_id: string }; Returns: Json }
      mcp_consent_page: { Args: never; Returns: number }
      mcp_correct_added_water: {
        Args: { p_addition_id: string; p_amount: number; p_unit: string }
        Returns: Json
      }
      mcp_create_gym_routine: {
        Args: { payload: Json }
        Returns: {
          id: string
          repeated: boolean
        }[]
      }
      mcp_create_session_plan: {
        Args: { payload: Json }
        Returns: {
          id: string
          repeated: boolean
          updated_at: string
        }[]
      }
      mcp_delete_food_entry: { Args: { p_id: string }; Returns: Json }
      mcp_delete_gym_routine: {
        Args: { p_id: string }
        Returns: {
          id: string
          restorable_until: string
          title: string
          workouts_kept: number
        }[]
      }
      mcp_delete_session_plan: {
        Args: { p_id: string }
        Returns: {
          id: string
          restorable_until: string
          sessions_kept: number
          title: string
        }[]
      }
      mcp_discard_training_plan_draft: {
        Args: { p_draft_id: string }
        Returns: Json
      }
      mcp_draft_plan_change: {
        Args: { p_operations: Json; p_plan_id?: string }
        Returns: Json
      }
      mcp_draft_race_change: {
        Args: { p_change: Json; p_plan_id?: string }
        Returns: Json
      }
      mcp_draft_training_plan: {
        Args: {
          p_overlap?: string
          p_plan: Json
          p_request_id?: string
          p_weeks: Json
        }
        Returns: Json
      }
      mcp_get_goals: { Args: never; Returns: Json }
      mcp_get_saved_meal: { Args: { p_id: string }; Returns: Json }
      mcp_gym_routines: {
        Args: never
        Returns: {
          exercise_count: number
          exercises: Json
          id: string
          is_public_template: boolean
          made_by_claude: boolean
          made_by_connected_app: boolean
          notes: string
          notes_withheld: boolean
          title: string
          title_withheld: boolean
          updated_at: string
        }[]
      }
      mcp_gym_workouts: {
        Args: { p_from: string; p_limit?: number; p_to: string }
        Returns: {
          duration_s: number
          from_routine_id: string
          id: string
          logged_by_connected_app: boolean
          notes: string
          notes_withheld: boolean
          set_count: number
          sets: Json
          started_at: string
          title: string
          title_withheld: boolean
          volume_kg: number
        }[]
      }
      mcp_hand_entered_runs: {
        Args: { p_run_ids: string[] }
        Returns: {
          run_id: string
        }[]
      }
      mcp_hidden_run_counts: {
        Args: { p_from: string; p_to: string }
        Returns: {
          hidden_count: number
          week_start: string
        }[]
      }
      mcp_link_run_to_route: { Args: { payload: Json }; Returns: Json }
      mcp_list_food_log: {
        Args: { p_from: string; p_limit: number; p_to: string }
        Returns: Json[]
      }
      mcp_list_gear: { Args: never; Returns: Json }
      mcp_list_run_notes: {
        Args: { p_before?: string; p_limit?: number }
        Returns: Json
      }
      mcp_list_saved_meals: { Args: never; Returns: Json }
      mcp_list_saved_routes: { Args: never; Returns: Json }
      mcp_list_settings: { Args: never; Returns: Json }
      mcp_log_body_weight: { Args: { payload: Json }; Returns: Json }
      mcp_log_food: {
        Args: { payload: Json }
        Returns: {
          entry: Json
          repeated: boolean
        }[]
      }
      mcp_log_gym_workout: {
        Args: { payload: Json }
        Returns: {
          id: string
          repeated: boolean
          set_count: number
          started_at: string
          volume_kg: number
        }[]
      }
      mcp_log_manual_run: {
        Args: { payload: Json }
        Returns: {
          followers_only: boolean
          id: string
          is_public: boolean
          refusal: string
          repeated: boolean
          started_at: string
        }[]
      }
      mcp_log_saved_meal: {
        Args: { payload: Json }
        Returns: {
          entry: Json
          repeated: boolean
        }[]
      }
      mcp_log_session: {
        Args: { payload: Json }
        Returns: {
          adherence: string
          completed_steps: number
          id: string
          repeated: boolean
          set_count: number
          started_at: string
          total_steps: number
        }[]
      }
      mcp_mark_planned_workout: {
        Args: { p_confirmed?: boolean; p_done: boolean; p_workout_id: string }
        Returns: Json
      }
      mcp_marked_done_workouts: {
        Args: { p_from: string; p_to: string }
        Returns: {
          kind: string
          scheduled_date: string
          target_distance_m: number
        }[]
      }
      mcp_nutrition_plan: { Args: never; Returns: Json }
      mcp_nutrition_targets: { Args: { p_day: string }; Returns: Json }
      mcp_pause_training_plan: { Args: { p_plan_id: string }; Returns: Json }
      mcp_personal_records: {
        Args: never
        Returns: {
          achieved_at: string
          best_time_s: number
          distance: string
          entered_by_hand: boolean
          faster_hidden: boolean
        }[]
      }
      mcp_plan_workouts: {
        Args: {
          p_from: string
          p_plan_ids: string[]
          p_race_only?: boolean
          p_to: string
        }
        Returns: {
          completed: boolean
          completed_by_hidden_run: boolean
          completed_run_distance_m: number
          completed_run_id: string
          completed_run_started_at: string
          edited_by_coach: boolean
          id: string
          kind: string
          notes: string
          notes_withheld: boolean
          pace_zone: string
          phase: string
          plan_id: string
          race_name: string
          race_name_withheld: boolean
          race_priority: string
          scheduled_date: string
          skipped: boolean
          steps: Json
          target_distance_m: number
          target_duration_seconds: number
          target_pace_end_sec_per_km: number
          target_pace_sec_per_km: number
          target_rpe_max: number
          target_rpe_min: number
          week_index: number
        }[]
      }
      mcp_record_tool_call: {
        Args: { p_arg_keys: string[]; p_outcome: string; p_tool: string }
        Returns: undefined
      }
      mcp_rename_saved_route: { Args: { payload: Json }; Returns: Json }
      mcp_rename_training_plan: {
        Args: { p_current_name: string; p_new_name: string; p_plan_id: string }
        Returns: Json
      }
      mcp_request_food_entry_delete: {
        Args: { p_entry_id: string; p_request_id: string }
        Returns: Json
      }
      mcp_request_food_entry_edit: { Args: { payload: Json }; Returns: Json }
      mcp_request_gym_routine_delete: {
        Args: { p_request_id: string; p_routine_id: string }
        Returns: Json
      }
      mcp_request_gym_routine_edit: { Args: { payload: Json }; Returns: Json }
      mcp_request_gym_workout_delete: {
        Args: { p_request_id: string; p_workout_id: string }
        Returns: Json
      }
      mcp_request_gym_workout_edit: { Args: { payload: Json }; Returns: Json }
      mcp_request_plan_end: {
        Args: { p_end_as: string; p_plan_id: string; p_request_id: string }
        Returns: Json
      }
      mcp_request_run_delete: {
        Args: { p_request_id: string; p_run_id: string }
        Returns: Json
      }
      mcp_request_run_edit: { Args: { payload: Json }; Returns: Json }
      mcp_request_saved_meal_delete: {
        Args: { p_request_id: string; p_saved_meal_id: string }
        Returns: Json
      }
      mcp_request_saved_meal_edit: { Args: { payload: Json }; Returns: Json }
      mcp_request_setting_change: { Args: { payload: Json }; Returns: Json }
      mcp_request_water_total: { Args: { payload: Json }; Returns: Json }
      mcp_resume_training_plan: {
        Args: { p_new_end_date?: string; p_plan_id: string }
        Returns: Json
      }
      mcp_retire_gear: { Args: { payload: Json }; Returns: Json }
      mcp_run_laps: {
        Args: { p_run_id: string }
        Returns: {
          lap: Json
        }[]
      }
      mcp_run_motion: {
        Args: { p_run_ids: string[] }
        Returns: {
          moving_time_s: number
          run_id: string
          splits_km: Json
          splits_mi: Json
        }[]
      }
      mcp_save_plan_change: {
        Args: {
          p_apply_without_coach?: boolean
          p_confirmed?: boolean
          p_draft_id: string
        }
        Returns: Json
      }
      mcp_search_races: {
        Args: {
          p_distance?: string
          p_from?: string
          p_limit?: number
          p_name?: string
          p_place?: string
          p_to?: string
        }
        Returns: Json
      }
      mcp_session_plan_usage: {
        Args: never
        Returns: {
          last_followed_at: string
          plan_id: string
          times_followed: number
        }[]
      }
      mcp_session_workouts: {
        Args: {
          p_from?: string
          p_limit?: number
          p_plan_id?: string
          p_to?: string
          p_workout_id?: string
        }
        Returns: {
          adherence: Json
          checkin: Json
          duration_s: number
          id: string
          plan_id: string
          started_at: string
          step_results: Json
          title: string
          title_withheld: boolean
        }[]
      }
      mcp_set_goals: { Args: { payload: Json }; Returns: Json }
      mcp_set_nutrition_plan: { Args: { payload: Json }; Returns: Json }
      mcp_spend_tool_call: {
        Args: never
        Returns: {
          allowed: boolean
          retry_after_seconds: number
        }[]
      }
      mcp_tag_run_gear: { Args: { payload: Json }; Returns: Json }
      mcp_tool_failures_summary: { Args: { p_within?: string }; Returns: Json }
      mcp_tool_flags: { Args: never; Returns: Json }
      mcp_training_load: { Args: never; Returns: Json }
      mcp_training_plans: {
        Args: never
        Returns: {
          end_date: string
          goal_distance_m: number
          goal_event: string
          goal_time_seconds: number
          id: string
          name: string
          paused_at: string
          start_date: string
          status: string
          trimmed_at: string
          written_by: string
        }[]
      }
      mcp_training_prefs: {
        Args: never
        Returns: {
          time_zone: string
          week_start_day: string
        }[]
      }
      mcp_undo_gym_workout: {
        Args: { p_id: string }
        Returns: {
          id: string
          restorable_until: string
          started_at: string
        }[]
      }
      mcp_undo_manual_run: {
        Args: { p_id: string }
        Returns: {
          id: string
          repeated: boolean
          restorable_until: string
          started_at: string
        }[]
      }
      mcp_undo_plan_change: { Args: { p_change_id: string }; Returns: Json }
      mcp_undoable_gym_workouts: {
        Args: { p_workout_ids: string[] }
        Returns: {
          workout_id: string
        }[]
      }
      mcp_undoable_runs: {
        Args: { p_run_ids: string[] }
        Returns: {
          run_id: string
        }[]
      }
      mcp_update_food_entry: {
        Args: { changes: Json; p_id: string }
        Returns: Json
      }
      mcp_update_session_plan: {
        Args: { p_expected_updated_at: string; p_id: string; payload: Json }
        Returns: {
          id: string
          updated_at: string
        }[]
      }
      mcp_waiting_changes: { Args: never; Returns: Json }
      mcp_water_intake: { Args: { p_day: string }; Returns: Json }
      merge_my_device_settings: {
        Args: {
          p_changes: Json
          p_device_id: string
          p_label?: string
          p_platform: string
        }
        Returns: Json
      }
      merge_my_device_settings_in_order: {
        Args: {
          p_certain?: boolean
          p_change_id: string
          p_changes: Json
          p_device_id: string
          p_label?: string
          p_line?: string
          p_made_us: number
          p_n?: number
          p_platform: string
          p_sent_us: number
        }
        Returns: Json
      }
      merge_my_settings: { Args: { p_changes: Json }; Returns: Json }
      merge_my_settings_in_order: {
        Args: {
          p_certain?: boolean
          p_change_id: string
          p_changes: Json
          p_line?: string
          p_made_us: number
          p_n?: number
          p_sent_us: number
        }
        Returns: Json
      }
      move_plan_workout: {
        Args: { p_date: string; p_workout_id: string }
        Returns: string
      }
      move_to_trash: {
        Args: { p_expected_updated_at?: string; p_id: string; p_kind: string }
        Returns: string
      }
      my_active_challenges: {
        Args: never
        Returns: {
          activity_type: string
          club_id: string
          completed_at: string
          created_at: string
          creator_id: string
          description: string
          ends_at: string
          goal_value: number
          id: string
          is_public: boolean
          metric: string
          my_rank: number
          my_value: number
          participant_count: number
          scope: string
          starts_at: string
          title: string
        }[]
      }
      my_course_bests: {
        Args: { p_segment_ids: string[] }
        Returns: {
          best_seconds: number
          global_segment_id: string
        }[]
      }
      my_discoverable_area: { Args: never; Returns: string }
      my_organiser_disputes: {
        Args: never
        Returns: {
          acted_at: string
          action: string
          deadline_at: string
          note: string
          organiser_club_id: string
          organiser_club_name: string
          organiser_club_slug: string
          side: string
          target_id: string
          target_kind: string
          target_label: string
        }[]
      }
      my_pending_safety_requests: {
        Args: never
        Returns: {
          created_at: string
          has_phone: boolean
          id: string
          owner_name: string
        }[]
      }
      my_race_sessions: {
        Args: never
        Returns: {
          course_id: string
          effective_status: string
          event_id: string
          event_timezone: string
          event_title: string
          instance_start: string
          scheduled_start_at: string
          server_now: string
          start_mode: string
          started_at: string
          status: string
          window_closes_at: string
          window_opens_at: string
        }[]
      }
      my_returned_payment: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: {
          amount_cents: number
          currency: string
          reason: string
        }[]
      }
      my_share_ref: { Args: never; Returns: string }
      my_share_stats: {
        Args: never
        Returns: {
          bot_visits: number
          entity_id: string
          joins: number
          kind: string
          ref_joins: number
          ref_starts: number
          ref_visits: number
          signups: number
          starts: number
          title: string
          visits: number
        }[]
      }
      narrow_trashed_strava_run: {
        Args: {
          p_followers_only: boolean
          p_is_public: boolean
          p_run_id: string
          p_strava_audience: string
          p_user_id: string
        }
        Returns: boolean
      }
      nearby_routes: {
        Args: {
          lat: number
          lng: number
          max_results?: number
          radius_m?: number
        }
        Returns: {
          club_id: string | null
          created_at: string | null
          distance_m: number | null
          elevation_m: number | null
          featured_at: string | null
          id: string | null
          is_featured: boolean | null
          is_official: boolean | null
          is_public: boolean | null
          name: string | null
          official_distance_m: number | null
          run_count: number | null
          slug: string | null
          surface: string | null
          tags: string[] | null
          updated_at: string | null
          user_id: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "public_routes"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      normalise_exercise_name: { Args: { p_name: string }; Returns: string }
      notify_data_export_failed: {
        Args: { p_export_job_id: string }
        Returns: boolean
      }
      notify_data_export_ready: {
        Args: { p_export_job_id: string }
        Returns: boolean
      }
      organiser_dispute_history: {
        Args: { p_target_id: string; p_target_kind: string }
        Returns: {
          action: string
          actor_id: string
          created_at: string
          deadline_at: string
          id: number
          note: string
          organiser_club_id: string
          organiser_club_name: string
          target_owner_id: string
        }[]
      }
      park_alert_watch_targets: {
        Args: never
        Returns: {
          courses: Json
          nps_park_code: string
          park_id: string
        }[]
      }
      park_collection_ticks: {
        Args: never
        Returns: {
          collection_id: string
          done_at: string
          park_id: string
          unit_key: string
        }[]
      }
      park_course_group_runs: {
        Args: { p_course_ids: string[] }
        Returns: {
          clubs: Json
          id: string
          park_course_id: string
          recurrence_byday: string[]
          recurrence_count: number
          recurrence_freq: string
          recurrence_until: string
          starts_at: string
          timezone: string
          title: string
        }[]
      }
      park_course_line_spread: {
        Args: { p_course_id: string }
        Returns: {
          iqr_m: number
          station_m: number
        }[]
      }
      park_course_month_runners: {
        Args: { p_park_id: string }
        Returns: {
          course_id: string
          runners: number
        }[]
      }
      park_course_records: {
        Args: never
        Returns: {
          course_id: string
          display_name: string
          season: number
          time_seconds: number
          user_id: string
        }[]
      }
      park_course_records_verified: { Args: never; Returns: boolean }
      park_course_status_history: {
        Args: { p_course_id: string }
        Returns: {
          action: string
          actor_id: string
          created_at: string
          id: number
          note: string
          reports_resolved: number
          status_before: string
        }[]
      }
      park_month: {
        Args: { p: Database["public"]["Tables"]["parks"]["Row"] }
        Returns: number
      }
      park_nps_sweep_targets: {
        Args: never
        Returns: {
          courses: Json
          nps_park_code: string
          park_id: string
        }[]
      }
      park_season: {
        Args: { p: Database["public"]["Tables"]["parks"]["Row"] }
        Returns: number
      }
      park_ticks: {
        Args: never
        Returns: {
          done_at: string
          park_id: string
        }[]
      }
      park_usfs_sweep_targets: {
        Args: never
        Returns: {
          centroid_lat: number
          centroid_lng: number
          courses: Json
          name: string
          park_id: string
        }[]
      }
      payment_problems: {
        Args: never
        Returns: {
          amount_cents: number
          currency: string
          problem_id: string
          reason: string
          since: string
          stripe_checkout_session_id: string
          stripe_payment_intent_id: string
        }[]
      }
      payment_problems_summary: { Args: never; Returns: Json }
      personal_records: {
        Args: never
        Returns: {
          achieved_at: string
          best_time_s: number
          distance: string
        }[]
      }
      plan_calendar_feed_events: { Args: { p_feed_id: string }; Returns: Json }
      plan_calendar_feed_status: {
        Args: never
        Returns: {
          created_at: string
          last_fetched_at: string
        }[]
      }
      plan_change_request_warnings: {
        Args: { p_request_id: string; p_today: string }
        Returns: Json
      }
      plan_return_state: {
        Args: { p_plan_id: string }
        Returns: {
          eased_workout_ids: string[]
          spent: boolean
        }[]
      }
      plan_started_from: { Args: { p_plan_id: string }; Returns: Json }
      plan_workout_link_candidates: {
        Args: { p_run_id: string }
        Returns: {
          day_offset: number
          kind: Database["public"]["Enums"]["workout_kind"]
          plan_id: string
          scheduled_date: string
          target_distance_m: number
          target_duration_seconds: number
          workout_id: string
        }[]
      }
      popular_route_tags: {
        Args: { tag_limit?: number }
        Returns: {
          route_count: number
          tag: string
        }[]
      }
      post_course_alert: {
        Args: {
          p_kind: string
          p_listing_id: string
          p_message: string
          p_route_id: string
        }
        Returns: string
      }
      post_group_run: {
        Args: {
          p_cadence: string
          p_distance_m?: number
          p_meet_label: string
          p_meet_lat: number
          p_meet_lng: number
          p_pace_target_sec?: number
          p_park_course_id?: string
          p_public_place_ack: boolean
          p_start_time: string
          p_timezone: string
          p_title: string
          p_weekday: string
        }
        Returns: string
      }
      privacy_aware_route_geom: {
        Args: { p_user_id: string; p_waypoints: Json }
        Returns: unknown
      }
      privacy_aware_start_point: {
        Args: { p_waypoints: Json; p_zones: Json }
        Returns: unknown
      }
      privacy_coarsen_coord: { Args: { coord: number }; Returns: number }
      privacy_distance_m: {
        Args: { lat1: number; lat2: number; lng1: number; lng2: number }
        Returns: number
      }
      privacy_in_any_zone: {
        Args: { lat: number; lng: number; zones_json: Json }
        Returns: boolean
      }
      profile_follow_summary: {
        Args: { p_user_id: string }
        Returns: {
          content_visible: boolean
          follower_count: number
          following_count: number
          profile_private: boolean
          viewer_follows: boolean
          viewer_requested: boolean
        }[]
      }
      propose_plan_change: {
        Args: {
          p_include_following: boolean
          p_plan_id: string
          p_today: string
          p_weeks: Json
          p_workouts: Json
        }
        Returns: string
      }
      prune_sign_in_devices: { Args: never; Returns: number }
      public_events_in_bbox: {
        Args: {
          p_days?: number
          p_limit?: number
          p_max_lat: number
          p_max_lng: number
          p_min_lat: number
          p_min_lng: number
        }
        Returns: {
          cancelled_starts: string[]
          category: string
          club_id: string
          club_name: string
          club_slug: string
          duration_min: number
          host_run: boolean
          id: string
          lat: number
          lng: number
          park_course: Json
          recurrence_byday: string[]
          recurrence_count: number
          recurrence_freq: string
          recurrence_until: string
          starts_at: string
          timezone: string
          title: string
        }[]
      }
      public_plan_share: { Args: { p_id: string }; Returns: Json }
      public_plan_share_enabled: { Args: never; Returns: boolean }
      public_profile_by_id: {
        Args: { p_id: string }
        Returns: {
          avatar_url: string
          display_name: string
          id: string
        }[]
      }
      public_recap_by_id: {
        Args: { p_id: string }
        Returns: {
          id: string
          period_key: string
          period_kind: string
          snapshot: Json
          user_id: string
        }[]
      }
      public_run_counts: {
        Args: { p_user_ids: string[] }
        Returns: {
          public_run_count: number
          user_id: string
        }[]
      }
      public_run_gear: {
        Args: { p_run_id: string }
        Returns: {
          brand: string
          id: string
          kind: string
          model: string
          name: string
        }[]
      }
      publish_gym_routine_as_template: {
        Args: { p_club_id: string; p_routine_id: string }
        Returns: string
      }
      publish_plan_to_library: { Args: { p_plan_id: string }; Returns: string }
      purge_finished_unmatched_payments: { Args: never; Returns: number }
      purge_stale_mcp_tool_calls: { Args: never; Returns: number }
      purge_stale_plan_change_drafts: { Args: never; Returns: number }
      purge_stale_training_plan_drafts: { Args: never; Returns: number }
      race_board_changes: {
        Args: { p_event_id: string; p_instance_start: string; p_since?: string }
        Returns: Json
      }
      race_course_review_queue: {
        Args: never
        Returns: {
          listing_id: string
          name: string
          organiser_club_id: string
          pending_count: number
          race_date: string
        }[]
      }
      race_course_suggestions_for_review: {
        Args: { p_listing_id: string }
        Returns: {
          created_at: string
          id: string
          note: string
          route_club_id: string
          route_id: string
          route_name: string
        }[]
      }
      race_listing_photos: {
        Args: { p_limit?: number; p_listing_id: string }
        Returns: {
          caption: string
          created_at: string
          display_name: string
          id: string
          thumb_512_path: string
        }[]
      }
      race_match_candidates: {
        Args: {
          p_start_lat?: number
          p_start_lng?: number
          p_started_at: string
        }
        Returns: {
          course_distance_m: number
          distance_m: number
          distance_m_away: number
          entry_url: string
          finish_gate_bearing_deg: number
          finish_gate_lat: number
          finish_gate_lng: number
          gate_half_width_m: number
          id: string
          is_verified: boolean
          location_label: string
          location_lat: number
          location_lng: number
          name: string
          organiser_is_official: boolean
          provider: string
          provider_race_id: string
          race_date: string
          results_url: string
          start_gate_bearing_deg: number
          start_gate_lat: number
          start_gate_lng: number
        }[]
      }
      race_pending_dnf_count: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: number
      }
      race_sessions_tick: { Args: never; Returns: undefined }
      recompute_challenge_completion: {
        Args: { p_challenge_id: string; p_user_id: string }
        Returns: undefined
      }
      recompute_event_ranks: {
        Args: { p_event_id: string; p_instance_start: string }
        Returns: undefined
      }
      record_ai_disclosure_consent: {
        Args: { p_version: number }
        Returns: {
          accepted_at: string
          version: number
        }[]
      }
      record_club_verification_check: {
        Args: {
          p_detail?: string
          p_method: string
          p_ok: boolean
          p_request_id: string
        }
        Returns: string
      }
      record_coach_consent: { Args: never; Returns: string }
      record_connector_consent: {
        Args: { p_authorization_id: string; p_page_version: number }
        Returns: undefined
      }
      record_course_line_survey: {
        Args: {
          p_course_id: string
          p_line_version: string
          p_matcher_version: number
          p_stations: Json
        }
        Returns: number
      }
      record_integration_refresh_refusal: {
        Args: {
          p_ends_link: boolean
          p_provider: string
          p_refused_refresh_token: string
          p_user_id: string
        }
        Returns: boolean
      }
      record_map_match_result: {
        Args: {
          p_algorithm: string
          p_algorithm_version: string
          p_error_message: string
          p_matched_at: string
          p_matched_track_url: string
          p_run_id: string
          p_source_track_url: string
          p_status: string
          p_track_version: string
        }
        Returns: boolean
      }
      record_park_course_attempts: {
        Args: {
          p_activity_type?: string
          p_attempts: Json
          p_matcher_version: number
          p_run_id: string
          p_track_version: string
        }
        Returns: string
      }
      record_park_nps_alerts: {
        Args: { p_flags: Json; p_park_id: string; p_seen_alert_ids: string[] }
        Returns: {
          created: number
          gone: number
          seen: number
        }[]
      }
      record_route_coverage: {
        Args: {
          p_covered_m?: number
          p_efforts: Json
          p_is_attempt?: boolean
          p_line_md5: string
          p_measure_version: number
          p_reversed?: boolean
          p_route_id: string
          p_route_m?: number
          p_run_id: string
          p_segments: string[]
          p_track_version: string
        }
        Returns: string
      }
      record_run_attestation: {
        Args: {
          p_app_verdict?: string
          p_device_verdicts: string[]
          p_licensing_verdict?: string
          p_passed: boolean
          p_platform: string
          p_reasons: string[]
          p_run_id: string
          p_token_issued_at?: string
          p_track_version: string
          p_verifier_version: number
        }
        Returns: string
      }
      record_run_climb: {
        Args: {
          p_climb_m: number
          p_run_id: string
          p_track_url: string
          p_track_version: string
        }
        Returns: boolean
      }
      record_run_motion: {
        Args: {
          p_axis_distance_m: number
          p_moving_time_s: number
          p_run_id: string
          p_splits_km: Json
          p_splits_mi: Json
          p_track_url: string
          p_track_version: string
        }
        Returns: boolean
      }
      record_run_signal_quality: {
        Args: {
          p_activity_type?: string
          p_detector_version: number
          p_findings: Json
          p_flags: string[]
          p_run_id: string
          p_track_version: string
        }
        Returns: string
      }
      record_segment_match: {
        Args: {
          p_activity_type?: string
          p_candidates: string[]
          p_efforts: Json
          p_max_lat: number
          p_max_lng: number
          p_min_lat: number
          p_min_lng: number
          p_run_id: string
          p_track_version: string
        }
        Returns: string
      }
      record_share_visit: {
        Args: { p_bot?: boolean; p_id: string; p_kind: string; p_ref?: string }
        Returns: undefined
      }
      redeem_coach_invite: { Args: { token: string }; Returns: string }
      refresh_club_member_count: {
        Args: { p_club_id: string }
        Returns: undefined
      }
      refresh_gym_workout_totals: {
        Args: { p_workout_id: string }
        Returns: undefined
      }
      refresh_personal_records_for_user: {
        Args: { p_user_id: string }
        Returns: undefined
      }
      refresh_route_run_count: {
        Args: { p_route_id: string }
        Returns: undefined
      }
      refund_coach_usage_slot: {
        Args: { p_spend_id: string; p_user_id: string }
        Returns: boolean
      }
      refund_rate_limit_slot: {
        Args: { p_bucket: string; p_spend_id: string; p_user_id: string }
        Returns: boolean
      }
      register_app_attest_key: {
        Args: {
          p_environment: string
          p_key_id: string
          p_public_key: string
          p_user_id: string
        }
        Returns: string
      }
      reject_club_verification: {
        Args: { p_reason: string; p_request_id: string }
        Returns: undefined
      }
      release_coach_turn: {
        Args: { p_turn_id: string; p_user_id: string }
        Returns: undefined
      }
      remove_group_member: {
        Args: { p_conversation_id: string; p_user_id: string }
        Returns: undefined
      }
      remove_run_deleted_on_strava: {
        Args: {
          p_activity_id: number
          p_confirmed: boolean
          p_deleted_at: string
          p_user_id: string
        }
        Returns: string
      }
      rename_group: {
        Args: { p_conversation_id: string; p_title: string }
        Returns: undefined
      }
      repeat_plan_week: {
        Args: {
          p_drop_week_id?: string
          p_plan_id: string
          p_today: string
          p_week_id: string
        }
        Returns: string
      }
      report_strava_deletion: {
        Args: {
          p_activity_id: number
          p_athlete_id: number
          p_event_time: number
        }
        Returns: undefined
      }
      request_distance_recompute: {
        Args: { p_run_id: string }
        Returns: undefined
      }
      request_follow: { Args: { p_target: string }; Returns: string }
      reschedule_plan_after_break: {
        Args: {
          p_break_from: string
          p_drop_week_ids?: string[]
          p_plan_id: string
          p_repeat_week_ids: string[]
          p_today: string
        }
        Returns: undefined
      }
      reschedule_plan_workouts: {
        Args: { p_moves: Json; p_plan_id: string }
        Returns: undefined
      }
      reset_event_course_gate: {
        Args: { p_course_id: string; p_which: string }
        Returns: undefined
      }
      resolve_organiser_dispute: {
        Args: {
          p_action: string
          p_deadline_days?: number
          p_note?: string
          p_target_id: string
          p_target_kind: string
        }
        Returns: number
      }
      resolve_target_reports: {
        Args: {
          p_resolution?: string
          p_status: string
          p_target_id: string
          p_target_kind: string
        }
        Returns: number
      }
      restart_training_plan: {
        Args: { p_plan_id: string; p_start_date: string }
        Returns: string
      }
      restore_deleted_item: {
        Args: { p_id: string; p_kind: string }
        Returns: string
      }
      restore_gym_workout_row: { Args: { p_row: Json }; Returns: boolean }
      resume_training_plan: {
        Args: {
          p_from_week_index?: number
          p_plan_id: string
          p_shift_weeks?: number
        }
        Returns: undefined
      }
      revert_plan_adjustment: {
        Args: { p_adjustment_id: string }
        Returns: number
      }
      review_race_course_suggestion: {
        Args: {
          p_approve: boolean
          p_route_id?: string
          p_source?: string
          p_suggestion_id: string
        }
        Returns: undefined
      }
      review_run_signal_quality: {
        Args: {
          p_activity_type?: string
          p_detector_version: number
          p_review_flags: string[]
          p_run_id: string
          p_track_version: string
        }
        Returns: string
      }
      revoke_club_verification: {
        Args: { p_club_id: string; p_reason: string }
        Returns: undefined
      }
      revoke_live_overlay_token: { Args: never; Returns: undefined }
      revoke_plan_calendar_feed: { Args: never; Returns: boolean }
      revoke_unmet_distance_achievements: {
        Args: { p_user: string }
        Returns: number
      }
      rotate_challenge_invite_token: {
        Args: { p_challenge_id: string }
        Returns: string
      }
      rotate_plan_calendar_feed: { Args: never; Returns: string }
      route_attempts: {
        Args: { p_route_id: string }
        Returns: {
          activity_type: string
          covered_fraction: number
          distance_m: number
          duration_s: number
          is_attempt: boolean
          run_id: string
          scored: boolean
          started_at: string
        }[]
      }
      route_conditions_for_viewer: {
        Args: { p_route_id: string }
        Returns: {
          condition: string
          created_at: string
          id: string
          lat: number | null
          lng: number | null
          note: string | null
          position_m: number | null
          route_id: string
          severity: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "route_conditions"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      route_coverage_run_source: {
        Args: { p_run_id: string }
        Returns: {
          line_md5: string
          line_start_m: number
          route_id: string
          segments: Json
          waypoints: Json
        }[]
      }
      route_coverage_runs: {
        Args: { p_after_run_id?: string; p_limit?: number; p_route_id: string }
        Returns: string[]
      }
      route_delete_impact: {
        Args: { p_route_id: string }
        Returns: {
          conditions_by_others: number
          events: number
          linked_runs: number
          markers: number
          photos: number
          race_listings: number
          reviews_by_others: number
          saved_by_others: number
          segment_efforts_by_others: number
          segments_by_others: number
          shares: number
        }[]
      }
      route_link_candidates: {
        Args: { p_max_results?: number; p_track_geojson: Json }
        Returns: {
          distance_m: number
          id: string
          name: string
          waypoints: Json
        }[]
      }
      route_markers_for_viewer: {
        Args: { p_route_id: string }
        Returns: {
          created_at: string
          id: string
          kind: string
          label: string
          lat: number
          lng: number
          meta: Json
          position_m: number | null
          route_id: string
          updated_at: string
          user_id: string
        }[]
        SetofOptions: {
          from: "*"
          to: "route_markers"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      route_photo_orphan_paths: {
        Args: { p_limit?: number; p_paths?: string[] }
        Returns: string[]
      }
      routes_intersecting_track: {
        Args: {
          caller_user_id: string
          max_results?: number
          tolerance_m?: number
          track_geojson: Json
        }
        Returns: {
          distance_m: number
          end_offset_m: number
          id: string
          name: string
          start_offset_m: number
        }[]
      }
      routes_within_box: {
        Args: {
          max_lat: number
          max_lng: number
          max_results?: number
          min_lat: number
          min_lng: number
        }
        Returns: {
          club_id: string | null
          created_at: string | null
          distance_m: number | null
          elevation_m: number | null
          featured_at: string | null
          id: string | null
          is_featured: boolean | null
          is_official: boolean | null
          is_public: boolean | null
          name: string | null
          official_distance_m: number | null
          run_count: number | null
          slug: string | null
          surface: string | null
          tags: string[] | null
          updated_at: string | null
          user_id: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "public_routes"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      run_attestation_enabled: { Args: never; Returns: boolean }
      run_attestation_source: {
        Args: { p_run_id: string }
        Returns: {
          source: string
          track_url: string
          track_version: string
          user_id: string
        }[]
      }
      run_comment_like_summary: {
        Args: { p_run_id: string }
        Returns: {
          comment_id: string
          like_count: number
          viewer_liked: boolean
        }[]
      }
      run_engagement_counts: {
        Args: { p_run_ids: string[] }
        Returns: {
          comment_count: number
          kudos_count: number
          run_id: string
        }[]
      }
      run_file_erase_paths: {
        Args: { p_limit?: number }
        Returns: {
          bucket: string
          path: string
        }[]
      }
      run_park_course_times: {
        Args: { p_run_id: string }
        Returns: {
          added_by_runner: boolean
          appeal_status: string
          counts_on_boards: boolean
          course_name: string
          course_short_name: string
          course_slug: string
          effort_id: string
          global_segment_id: string
          month: number
          month_rank: number
          park_name: string
          park_slug: string
          region_code: string
          season: number
          season_rank: number
          started_at: string
          state: string
          state_reason: string
          time_seconds: number
        }[]
      }
      run_park_courses_scored: { Args: { p_run_id: string }; Returns: boolean }
      run_reaction_summary: {
        Args: { p_run_id: string }
        Returns: {
          reaction: string
          reaction_count: number
          viewer_reacted: boolean
        }[]
      }
      run_streaks_for_user: {
        Args: { p_source?: string; p_tz?: string }
        Returns: {
          best_streak: number
          current_streak: number
        }[]
      }
      run_timing_pass_pending: { Args: { p_run_id: string }; Returns: boolean }
      runs_track_object_version: {
        Args: { p_track_url: string }
        Returns: string
      }
      safety_audience_enabled: { Args: never; Returns: boolean }
      safety_live_pings: {
        Args: { p_run_id: string; p_since?: string; p_token: string }
        Returns: {
          at: string
          coarse: boolean
          distance_m: number
          elapsed_s: number
          lat: number
          lng: number
          weak_gps: boolean
        }[]
      }
      safety_live_run: {
        Args: { p_run_id: string; p_token: string }
        Returns: {
          distance_m: number
          duration_s: number
          owner_name: string
          route_id: string
          started_at: string
        }[]
      }
      save_gym_routine: {
        Args: {
          p_expected_last_modified_at: string
          p_id: string
          payload: Json
        }
        Returns: {
          last_modified_at: string
          status: string
        }[]
      }
      save_gym_workout_edit: {
        Args: {
          p_expected_last_modified_at: string
          p_expected_sets: Json
          p_id: string
          p_patch: Json
          p_save_id?: string
          p_sent?: string[]
          p_sets: Json
        }
        Returns: Json
      }
      save_imported_runs: {
        Args: { p_runs: Json; p_tolerance_s: number }
        Returns: {
          distance_m: number
          duration_s: number
          id: string
          outcome: string
          run_index: number
          source: string
          started_at: string
        }[]
      }
      save_session_plan: {
        Args: { p_expected_updated_at: string; p_id: string; payload: Json }
        Returns: {
          status: string
          updated_at: string
        }[]
      }
      saved_place_enabled: { Args: never; Returns: boolean }
      search_clubs: {
        Args: {
          p_center_lat?: number
          p_center_lng?: number
          p_limit?: number
          p_query?: string
          p_radius_m?: number
        }
        Returns: {
          avatar_url: string | null
          created_at: string | null
          description: string | null
          facebook_url: string | null
          id: string
          instagram_url: string | null
          invite_token: string | null
          is_public: boolean | null
          is_verified: boolean
          join_policy: string
          kind: string
          location_label: string | null
          location_point: unknown
          member_count: number
          name: string
          owner_id: string
          requires_activity_waiver: boolean
          shadow_hidden: boolean
          slug: string
          strava_club_id: number | null
          strava_url: string | null
          updated_at: string | null
          website_url: string | null
        }[]
        SetofOptions: {
          from: "*"
          to: "clubs"
          isOneToOne: false
          isSetofReturn: true
        }
      }
      search_direct_messages: {
        Args: { p_limit?: number; p_query: string }
        Returns: {
          body: string
          conversation_id: string
          created_at: string
          deleted_partner_key: string
          id: string
          kind: string
          recipient_id: string
          sender_id: string
        }[]
      }
      search_public_events: {
        Args: {
          p_byday?: string
          p_cadence?: string
          p_category?: string
          p_center_lat?: number
          p_center_lng?: number
          p_limit?: number
          p_paid?: string
          p_query?: string
          p_radius_m?: number
          p_time?: string
        }
        Returns: {
          capacity: number
          category: string
          club_id: string
          club_name: string
          club_slug: string
          currency: string
          discipline: string
          distance_m: number
          duration_min: number
          host_run: boolean
          id: string
          park_course: Json
          price_cents: number
          recurrence_byday: string[]
          recurrence_freq: string
          starts_at: string
          timezone: string
          title: string
        }[]
      }
      search_race_listings: {
        Args: {
          p_center_lat?: number
          p_center_lng?: number
          p_distance?: string
          p_from?: string
          p_limit?: number
          p_newest_first?: boolean
          p_query?: string
          p_radius_m?: number
          p_to?: string
        }
        Returns: {
          distance_m: number
          distance_m_away: number
          entry_url: string
          id: string
          is_verified: boolean
          location_label: string
          name: string
          organiser_is_official: boolean
          provider: string
          provider_race_id: string
          race_date: string
          results_url: string
        }[]
      }
      search_user_profiles: {
        Args: { p_limit?: number; p_query: string }
        Returns: {
          avatar_url: string
          display_name: string
          id: string
        }[]
      }
      segment_backfill_runs: {
        Args: {
          p_after_run_id?: string
          p_limit?: number
          p_segment_id: string
        }
        Returns: {
          run_id: string
        }[]
      }
      segment_effort_ranks: {
        Args: { p_run_id: string }
        Returns: {
          effort_id: string
          rank: number
        }[]
      }
      segment_leaderboard_tiered: {
        Args: {
          p_age_band?: string
          p_club_id?: string
          p_gender?: string
          p_limit?: number
          p_segment_id: string
        }
        Returns: {
          age: number
          avatar_url: string
          display_name: string
          effort_id: string
          gender: string
          run_id: string
          started_at: string
          time_seconds: number
          user_id: string
        }[]
      }
      segment_match_run_source: {
        Args: { p_run_id: string }
        Returns: {
          metadata: Json
          track_url: string
          track_version: string
          user_id: string
        }[]
      }
      send_club_verification_email: {
        Args: { p_local_part: string; p_request_id: string }
        Returns: undefined
      }
      server_now: { Args: never; Returns: string }
      set_apple_refresh_token: {
        Args: {
          p_client_id: string
          p_refresh_token: string
          p_user_id: string
        }
        Returns: undefined
      }
      set_club_strava_link: {
        Args: { p_actor: string; p_club_id: string; p_strava_club_id: number }
        Returns: string
      }
      set_coach_ai_assist_consent: {
        Args: { p_link_id: string; p_version: number }
        Returns: {
          accepted_at: string | null
          ai_assist_consent_at: string | null
          ai_assist_consent_version: number | null
          athlete_id: string | null
          coach_id: string
          created_at: string
          ended_at: string | null
          id: string
          invite_token: string
          note: string | null
          status: string
        }
        SetofOptions: {
          from: "*"
          to: "coach_athletes"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      set_connector_level: {
        Args: { p_client_id: string; p_level: string }
        Returns: string
      }
      set_connector_run_notes: {
        Args: { p_allowed: boolean; p_client_id: string }
        Returns: undefined
      }
      set_conversation_archived: {
        Args: { p_archived: boolean; p_conversation_id: string }
        Returns: undefined
      }
      set_conversation_muted: {
        Args: { p_conversation_id: string; p_muted: boolean }
        Returns: undefined
      }
      set_conversation_unread: {
        Args: { p_conversation_id: string; p_unread: boolean }
        Returns: undefined
      }
      set_direct_message_reaction: {
        Args: { p_message_id: string; p_reaction: string }
        Returns: undefined
      }
      set_discoverable_area: {
        Args: { p_label?: string; p_lat: number; p_lng: number }
        Returns: string
      }
      set_event_course_gate: {
        Args: {
          p_bearing_deg: number
          p_course_id: string
          p_half_width_m: number
          p_lat: number
          p_lng: number
          p_which: string
        }
        Returns: undefined
      }
      set_event_photo_hidden: {
        Args: { p_hidden: boolean; p_photo_id: string }
        Returns: undefined
      }
      set_group_member_role: {
        Args: { p_conversation_id: string; p_role: string; p_user_id: string }
        Returns: undefined
      }
      set_gym_routine_public: {
        Args: { p_public: boolean; p_routine_id: string }
        Returns: undefined
      }
      set_integration_tokens: {
        Args: {
          p_access_token: string
          p_provider: string
          p_refresh_token: string
          p_token_expiry?: string
          p_user_id: string
        }
        Returns: undefined
      }
      set_integration_tokens_cas: {
        Args: {
          p_access_token: string
          p_expected_refresh_token: string
          p_provider: string
          p_refresh_token: string
          p_token_expiry?: string
          p_user_id: string
        }
        Returns: boolean
      }
      set_my_handle: { Args: { p_handle: string }; Returns: string }
      set_plan_goal_time: {
        Args: {
          p_changes: Json
          p_goal_time_seconds: number
          p_plan_id: string
          p_vdot: number
        }
        Returns: undefined
      }
      set_push_subscription: {
        Args: {
          p_device_id: string
          p_label?: string
          p_platform?: string
          p_subscription: Json
        }
        Returns: undefined
      }
      set_report_legal_hold: {
        Args: { p_hold: boolean; p_report_id: string }
        Returns: boolean
      }
      set_run_expected_return: {
        Args: { p_expected_return_at: string; p_run_id: string }
        Returns: boolean
      }
      set_run_photo_race_gallery: {
        Args: { p_photo_id: string; p_shared: boolean }
        Returns: undefined
      }
      set_safety_sms_opt_in: {
        Args: { p_id: string; p_opt_in: boolean }
        Returns: boolean
      }
      set_saved_place: {
        Args: { p_lat: number; p_lng: number }
        Returns: {
          lat: number
          lng: number
          updated_at: string
          user_id: string
        }
        SetofOptions: {
          from: "*"
          to: "user_saved_places"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      settings_clock_us: { Args: never; Returns: number }
      settle_park_alert_closures: {
        Args: {
          p_alerts: Json
          p_complete: boolean
          p_park_id: string
          p_seen_alert_ids: string[]
        }
        Returns: {
          reopened: number
          would_reopen: number
        }[]
      }
      settle_payment_problem: {
        Args: { p_note: string; p_problem_id: string; p_reason: string }
        Returns: undefined
      }
      settle_strava_track: {
        Args: { p_bests?: Json; p_run_id: string; p_track_url: string }
        Returns: boolean
      }
      share_attribution_enabled: { Args: never; Returns: boolean }
      share_coach_message: {
        Args: {
          p_coach_id: string
          p_coach_message_id: string
          p_paragraphs: number[]
        }
        Returns: {
          body: string | null
          coach_message_id: string | null
          conversation_id: string
          created_at: string
          deleted_partner_key: string | null
          edited_at: string | null
          id: string
          image_id: string | null
          is_group: boolean
          kind: string
          original_body: string | null
          read_at: string | null
          recipient_id: string | null
          route_id: string | null
          seen_at: string | null
          sender_id: string
          unsent_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "direct_messages"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      shift_training_plan: {
        Args: { p_days: number; p_plan_id: string; p_shift_following?: boolean }
        Returns: undefined
      }
      sign_in_browser_class: { Args: { p_ua: string }; Returns: string }
      sign_in_platform_class: { Args: { p_ua: string }; Returns: string }
      signup_source_enabled: { Args: never; Returns: boolean }
      spend_coach_usage_slot: {
        Args: { p_user_id: string }
        Returns: {
          spend_id: string
          used: number
        }[]
      }
      spend_rate_limit_slot: {
        Args: {
          p_bucket: string
          p_max: number
          p_user_id: string
          p_window_seconds: number
        }
        Returns: {
          allowed: boolean
          retry_after_seconds: number
          spend_id: string
        }[]
      }
      start_coach_turn: {
        Args: { p_spend?: boolean; p_turn_id: string; p_user_id: string }
        Returns: {
          outcome: string
          spend_id: string
          used: number
        }[]
      }
      start_drafted_plan: {
        Args: {
          p_apply_without_coach?: boolean
          p_confirmed?: boolean
          p_draft_id: string
        }
        Returns: Json
      }
      store_coach_answer: {
        Args: {
          p_complete: boolean
          p_content: string
          p_plan_id: string
          p_turn_id: string
          p_user_id: string
        }
        Returns: string
      }
      store_coach_question: {
        Args: {
          p_content: string
          p_plan_id: string
          p_turn_id: string
          p_user_id: string
        }
        Returns: string
      }
      strava_links_of_athlete: {
        Args: { p_athlete_id: number }
        Returns: {
          live: boolean
          read_all: boolean
          user_id: string
        }[]
      }
      strava_map_completion: { Args: { p_run_id: string }; Returns: string }
      strava_tracks_owed: {
        Args: { p_limit?: number; p_user_id: string }
        Returns: {
          activity_type: string
          marked: boolean
          run_id: string
          started_at: string
          strava_id: string
        }[]
      }
      submit_club_verification: {
        Args: { p_club_id: string; p_note?: string; p_organisation: string }
        Returns: string
      }
      submit_organiser_dispute: {
        Args: {
          p_club_id: string
          p_notes?: string
          p_target_id: string
          p_target_kind: string
        }
        Returns: string
      }
      submit_park_course_report: {
        Args: {
          p_contact_email?: string
          p_course_id: string
          p_notes: string
          p_reason: string
          p_reporter_id?: string
        }
        Returns: string
      }
      submit_report: {
        Args: {
          p_notes?: string
          p_reason: string
          p_target_id: string
          p_target_kind: string
        }
        Returns: string
      }
      suggest_race_course: {
        Args: { p_listing_id: string; p_note?: string; p_route_id: string }
        Returns: string
      }
      sweep_challenge_completions: { Args: never; Returns: undefined }
      take_strava_edit: {
        Args: {
          p_activity_id: number
          p_activity_type: string
          p_avg_bpm?: number
          p_bests?: Json
          p_distance_m: number
          p_duration_s: number
          p_elevation_m?: number
          p_name: string
          p_sport: string
          p_started_at: string
          p_track_stored?: boolean
          p_track_url?: string
          p_user_id: string
        }
        Returns: string
      }
      transfer_group_ownership: {
        Args: { p_conversation_id: string; p_user_id: string }
        Returns: undefined
      }
      trashed_runs_for_health_erase: {
        Args: { p_after?: string; p_limit?: number; p_user_id: string }
        Returns: {
          has_hr: boolean
          id: string
          track_url: string
        }[]
      }
      trim_training_plan: {
        Args: { p_new_end_date: string; p_plan_id: string }
        Returns: undefined
      }
      try_consume_strava_quota: {
        Args: { p_day_limit?: number; p_short_limit?: number }
        Returns: boolean
      }
      unblock_user: { Args: { p_target: string }; Returns: undefined }
      undo_change_request: { Args: { p_id: string }; Returns: string }
      undo_plan_change: { Args: { p_change_id: string }; Returns: Json }
      unlink_club_strava: { Args: { p_club_id: string }; Returns: boolean }
      unmatched_refunds_due: {
        Args: { p_limit: number }
        Returns: {
          record_id: string
          stripe_payment_intent_id: string
        }[]
      }
      unsend_direct_message: {
        Args: { p_message_id: string }
        Returns: {
          body: string | null
          coach_message_id: string | null
          conversation_id: string
          created_at: string
          deleted_partner_key: string | null
          edited_at: string | null
          id: string
          image_id: string | null
          is_group: boolean
          kind: string
          original_body: string | null
          read_at: string | null
          recipient_id: string | null
          route_id: string | null
          seen_at: string | null
          sender_id: string
          unsent_at: string | null
        }
        SetofOptions: {
          from: "*"
          to: "direct_messages"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      upcoming_races_in_bbox: {
        Args: {
          p_days?: number
          p_limit?: number
          p_max_lat: number
          p_max_lng: number
          p_min_lat: number
          p_min_lng: number
          p_official_only?: boolean
        }
        Returns: {
          distance_m: number
          has_course: boolean
          id: string
          is_official: boolean
          lat: number
          lng: number
          location_label: string
          name: string
          race_date: string
        }[]
      }
      update_live_overlay_settings: {
        Args: {
          p_delay_s: number
          p_show_heart_rate: boolean
          p_show_map: boolean
        }
        Returns: undefined
      }
      upsert_checkpoint_crossing: {
        Args: {
          p_bib?: string
          p_body_weight_kg?: number
          p_body_weight_pct?: number
          p_checkpoint_id: string
          p_event_id: string
          p_health_consent?: boolean
          p_in_time?: string
          p_instance_start: string
          p_medical_hold?: boolean
          p_medical_note?: string
          p_out_time?: string
          p_runner_name?: string
          p_user_id?: string
        }
        Returns: {
          bib: string | null
          body_weight_kg: number | null
          body_weight_pct: number | null
          checkpoint_id: string
          event_id: string
          id: string
          in_time: string | null
          instance_start: string
          medical_hold: boolean
          medical_note: string | null
          out_time: string | null
          recorded_at: string
          recorded_by: string | null
          runner_name: string | null
          updated_at: string
          user_id: string | null
        }
        SetofOptions: {
          from: "*"
          to: "checkpoint_crossings"
          isOneToOne: true
          isSetofReturn: false
        }
      }
      visible_people: {
        Args: { p_user_ids: string[] }
        Returns: {
          user_id: string
        }[]
      }
      weekly_mileage: {
        Args: { weeks_back?: number }
        Returns: {
          total_distance_m: number
          week_start: string
        }[]
      }
      withdraw_ai_disclosure_consent: { Args: never; Returns: undefined }
      withdraw_club_verification: {
        Args: { p_request_id: string }
        Returns: undefined
      }
      withdraw_coach_consent: { Args: never; Returns: undefined }
      withdraw_health_data_consent: { Args: never; Returns: undefined }
      withdraw_plan_change: {
        Args: { p_request_id: string }
        Returns: undefined
      }
    }
    Enums: {
      goal_event:
        | "distance_5k"
        | "distance_10k"
        | "distance_half"
        | "distance_full"
        | "custom"
      plan_phase: "base" | "build" | "peak" | "taper" | "race" | "graduation"
      workout_kind:
        | "easy"
        | "long"
        | "recovery"
        | "tempo"
        | "interval"
        | "marathon_pace"
        | "race"
        | "rest"
        | "walk_run"
    }
    CompositeTypes: {
      [_ in never]: never
    }
  }
}

type DatabaseWithoutInternals = Omit<Database, "__InternalSupabase">

type DefaultSchema = DatabaseWithoutInternals[Extract<keyof Database, "public">]

export type Tables<
  DefaultSchemaTableNameOrOptions extends
    | keyof (DefaultSchema["Tables"] & DefaultSchema["Views"])
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
        DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? (DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"] &
      DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Views"])[TableName] extends {
      Row: infer R
    }
    ? R
    : never
  : DefaultSchemaTableNameOrOptions extends keyof (DefaultSchema["Tables"] &
        DefaultSchema["Views"])
    ? (DefaultSchema["Tables"] &
        DefaultSchema["Views"])[DefaultSchemaTableNameOrOptions] extends {
        Row: infer R
      }
      ? R
      : never
    : never

export type TablesInsert<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Insert: infer I
    }
    ? I
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Insert: infer I
      }
      ? I
      : never
    : never

export type TablesUpdate<
  DefaultSchemaTableNameOrOptions extends
    | keyof DefaultSchema["Tables"]
    | { schema: keyof DatabaseWithoutInternals },
  TableName extends DefaultSchemaTableNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"]
    : never = never,
> = DefaultSchemaTableNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaTableNameOrOptions["schema"]]["Tables"][TableName] extends {
      Update: infer U
    }
    ? U
    : never
  : DefaultSchemaTableNameOrOptions extends keyof DefaultSchema["Tables"]
    ? DefaultSchema["Tables"][DefaultSchemaTableNameOrOptions] extends {
        Update: infer U
      }
      ? U
      : never
    : never

export type Enums<
  DefaultSchemaEnumNameOrOptions extends
    | keyof DefaultSchema["Enums"]
    | { schema: keyof DatabaseWithoutInternals },
  EnumName extends DefaultSchemaEnumNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"]
    : never = never,
> = DefaultSchemaEnumNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[DefaultSchemaEnumNameOrOptions["schema"]]["Enums"][EnumName]
  : DefaultSchemaEnumNameOrOptions extends keyof DefaultSchema["Enums"]
    ? DefaultSchema["Enums"][DefaultSchemaEnumNameOrOptions]
    : never

export type CompositeTypes<
  PublicCompositeTypeNameOrOptions extends
    | keyof DefaultSchema["CompositeTypes"]
    | { schema: keyof DatabaseWithoutInternals },
  CompositeTypeName extends PublicCompositeTypeNameOrOptions extends {
    schema: keyof DatabaseWithoutInternals
  }
    ? keyof DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"]
    : never = never,
> = PublicCompositeTypeNameOrOptions extends {
  schema: keyof DatabaseWithoutInternals
}
  ? DatabaseWithoutInternals[PublicCompositeTypeNameOrOptions["schema"]]["CompositeTypes"][CompositeTypeName]
  : PublicCompositeTypeNameOrOptions extends keyof DefaultSchema["CompositeTypes"]
    ? DefaultSchema["CompositeTypes"][PublicCompositeTypeNameOrOptions]
    : never

export const Constants = {
  graphql_public: {
    Enums: {},
  },
  public: {
    Enums: {
      goal_event: [
        "distance_5k",
        "distance_10k",
        "distance_half",
        "distance_full",
        "custom",
      ],
      plan_phase: ["base", "build", "peak", "taper", "race", "graduation"],
      workout_kind: [
        "easy",
        "long",
        "recovery",
        "tempo",
        "interval",
        "marathon_pace",
        "race",
        "rest",
        "walk_run",
      ],
    },
  },
} as const

