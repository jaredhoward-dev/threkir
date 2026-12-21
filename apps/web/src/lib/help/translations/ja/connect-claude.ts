import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'connect-claude',
	title: 'Claude をトレーニングに接続する',
	summary: 'Claude にランとプランを読ませ、見られることと変更できること、できないことを確認し、いつでもアクセスを削除できます。',
	sections: [
		{
			heading: 'Claude を接続する',
			blocks: [
				{
					type: 'steps',
					items: [
						'ウェブ版またはデスクトップアプリの Claude で「設定」から「コネクタ」を開き、次のアドレスでカスタムコネクタを追加します: https://mcbgrgvegqcmdmtraikl.supabase.co/functions/v1/mcp',
						'「接続」を選びます。Claude から Threkir に移動するので、求められたらサインインします。',
						'Threkir には、どのアプリが求めているか、戻り先のアドレス、そのアプリが見られることと変更できることがすべて表示されます。そのアドレスから自分で接続を始めた場合にだけ許可してください。',
						'接続するには **アクセスを許可**、やめるには **拒否** を選びます。どちらの場合も Claude に戻ります。',
					],
				},
				{
					type: 'p',
					text: '接続すると、Claude はどのチャットでもあなたのトレーニングを使えます。スマートフォンの Claude アプリでも使えます。たとえば、今週の振り返りや明日のプランの内容を聞いてみてください。',
				},
				{
					type: 'note',
					tone: 'caution',
					text: '接続済みのアプリを使えるのは 18 歳以上のメンバーだけで、先に Threkir で年齢を確認しておく必要があります。Claude Code はまだ Threkir にサインインできません。',
				},
			],
		},
		{
			heading: 'Claude が見られること',
			blocks: [
				{
					type: 'list',
					items: [
						'ランの概要: 日付、アクティビティの種類、距離、時間、ペース、獲得標高、ラップ。',
						'週ごとの合計、レース、自己ベスト。',
						'過去と今後のトレーニングプランと、各ワークアウトのステップとメモ。心拍数に触れたメモは渡されません。',
						'フォローアロング・セッション。',
						'健康データの同意をしている場合のみ: 食事記録、1 日の栄養目標、フォローアロング・セッションの前に付けたチェックインのスコア。',
					],
				},
			],
		},
		{
			heading: 'Claude が変更できること',
			blocks: [
				{
					type: 'p',
					text: 'Claude が変更できるのは、Threkir が有効にしている項目だけです。同意画面にすべて表示されるので、まとめて一度同意します。',
				},
				{
					type: 'list',
					items: [
						'自分のセッションプラン: 作成、編集、削除。',
						'健康データの同意をしている場合の食事記録: 食事の追加と、過去 30 日以内に Claude が追加した食事の変更や削除。',
						'トレーニング: あなたが伝えたランの記録と、予定したワークアウトの移動、編集、追加、スキップ。変更はワークアウトが完了するか再び変更されるまで元に戻せます。コーチのプランへの変更は、別の選択をしない限り、まずコーチに送られます。',
					],
				},
			],
		},
		{
			heading: 'Claude が見られないこと',
			blocks: [
				{
					type: 'list',
					items: [
						'GPS トラックや走った場所。',
						'心拍数。',
						'Apple Health、Health Connect、Strava、Garmin の 4 つのソースからのデータ。Claude が知るのは、週の中でいくつ除外されたかなどのわずかな事実だけで、欠けているものがあると伝えるために使われます。',
						'体重、身長、年齢、性別。',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'この 4 つのソースが除外されるため、Claude の週ごとの合計はアプリより少なくなることがあります。Threkir でのデータの扱いについては [[guide:your-data-and-privacy|データとプライバシー]] をご覧ください。',
				},
			],
		},
		{
			heading: 'Claude の接続を解除する',
			blocks: [
				{
					type: 'steps',
					items: [
						'ウェブで「設定」の [[route:/settings/integrations|連携]] を開きます。',
						'**接続済みのアプリ** で Claude を探し、**アクセスを削除** を選んで確定します。',
					],
				},
				{
					type: 'p',
					text: 'Claude はすぐにアクセスできなくなります。もう一度使うには、Claude から再度接続してください。',
				},
			],
		},
	],
	sources: {
		'title': '243429f98990f181',
		'summary': 'a62dd741e093c021',
		's0.heading': 'afbabbba4f2d2481',
		's0.b0.i0': '7e474de1af2372a0',
		's0.b0.i1': '9482f2ecd0dba5e3',
		's0.b0.i2': '83259a825df789f9',
		's0.b0.i3': '567f0bfda9b46a03',
		's0.b1': '955f6395e9720d9f',
		's0.b2': '46b5ab49c5c37ddf',
		's1.heading': '9de94b078fc1b438',
		's1.b0.i0': 'f945ed5dcfb3c950',
		's1.b0.i1': '499906be736aa46f',
		's1.b0.i2': 'f4027332b856dfed',
		's1.b0.i3': '3c8e5a2c418f5c1a',
		's1.b0.i4': '51a9ecfab8f05a74',
		's2.heading': '8f5a043812a2a1a5',
		's2.b0': '7f95f67b77f9b049',
		's2.b1.i0': '516994425ad515d4',
		's2.b1.i1': 'fad78ac9ccfa371b',
		's2.b1.i2': '76c4b49b871c1db5',
		's3.heading': '1c45695d70e34218',
		's3.b0.i0': 'e097a8ee8903e42b',
		's3.b0.i1': 'b2e0a2eaaeb3ecb2',
		's3.b0.i2': 'a5e7b9b14129cf11',
		's3.b0.i3': '2b6cd5c37e365cc3',
		's3.b1': 'cd50f859cfb2e2fb',
		's4.heading': 'e5b80a9287804799',
		's4.b0.i0': '444fa84698007fb7',
		's4.b0.i1': 'd31515448c9ae7f8',
		's4.b1': '0c59a7140cb62c0c',
	},
};
