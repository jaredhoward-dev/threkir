import type { GuideTranslation } from '../../types';

export const translation: GuideTranslation = {
	id: 'your-plan-adjusts-when-you-miss-a-session',
	title: 'Seu plano se ajusta quando você perde um treino',
	summary: 'Com o Pro, seu plano muda suas próximas corridas quando você perde uma sessão-chave, um longão ou vários dias, e você sempre pode manter a semana original.',
	sections: [
		{
			heading: 'O que ele faz',
			blocks: [
				{
					type: 'p',
					text: 'A vida às vezes atrapalha um plano. Quando você perde uma sessão-chave, um longão ou vários dias seguidos, o Threkir calcula como devem ser suas próximas corridas e, com o Pro, muda para você. Você não precisa tocar em nada.',
				},
				{
					type: 'p',
					text: 'Depois de uma mudança, seu plano mostra o que mudou e por quê.',
				},
			],
		},
		{
			heading: 'O que dispara o ajuste',
			blocks: [
				{
					type: 'list',
					items: [
						'Você perde uma sessão-chave, como um treino de ritmo ou intervalado.',
						'Você perde um longão.',
						'Você perde vários dias seguidos.',
						'Você volta depois de uma pausa de uma semana ou mais e escolhe manter seu plano como está.',
						'Você recomeça seu plano depois de uma pausa de quatro semanas ou mais.',
					],
				},
				{
					type: 'p',
					text: 'O Threkir verifica quando você abre seu plano, então a mudança aparece na próxima vez que você olhar, e não no momento em que perde uma corrida. Uma corrida leve que você perde é simplesmente deixada de lado: nada muda por causa dela.',
				},
			],
		},
		{
			heading: 'O que ele nunca faz',
			blocks: [
				{
					type: 'list',
					items: [
						'Nunca pede mais corrida do que a semana tinha antes da mudança.',
						'Nunca muda o dia da sua prova.',
						'Nunca mexe no polimento, as semanas mais leves antes da prova, nem na semana da prova.',
						'Nunca muda dias que já passaram.',
						'Nunca muda um plano atribuído pelo seu treinador sem avisá-lo. Enquanto for seu treinador, essa pessoa pode ver o que mudou, mas só você pode manter a semana original.',
					],
				},
				{
					type: 'note',
					tone: 'tip',
					text: 'Um treino pode ir para outro dia da mesma semana, ficar mais curto ou ser retirado. Nada vai para outra semana.',
				},
			],
		},
		{
			heading: 'Manter a semana original',
			blocks: [
				{
					type: 'p',
					text: 'Se preferir a semana como estava, escolha manter a semana original no local onde a mudança é mostrada. Suas sessões voltam aos dias e distâncias que tinham antes, exceto as que você já correu, ignorou ou mudou desde então, ou cujo dia já passou.',
				},
				{
					type: 'p',
					text: 'Você pode fazer isso mesmo depois que seu Pro terminar.',
				},
				{
					type: 'p',
					text: 'Se o seu treinador deu o plano a você e já viu a mudança, o Threkir avisa essa pessoa quando pelo menos uma sessão é restaurada.',
				},
			],
		},
		{
			heading: 'Pro e grátis',
			blocks: [
				{
					type: 'p',
					text: 'Seu plano de treino é grátis. As sugestões que você mesmo aceita também são, como compensar um longão perdido.',
				},
				{
					type: 'p',
					text: 'O plano se ajustar sozinho faz parte do Pro. Sem o Pro, seu plano fica como está, e o Threkir diz o que o Pro teria mudado.',
				},
				{
					type: 'p',
					text: 'Veja [[guide:what-pro-includes|O que o Pro inclui]] ou abra [[route:/settings/upgrade|Pro e apoio]].',
				},
			],
		},
	],
	sources: {
		title: 'ae4fc384b8f29add',
		summary: 'd1b5b6b9db2c7ce1',
		's0.heading': 'c74ea9dc9cd25b58',
		's0.b0': '4d4d13be2e6dffff',
		's0.b1': 'e2b30616edcb28af',
		's1.heading': 'dc120e888b431427',
		's1.b0.i0': '04ca151eb4dfbf1e',
		's1.b0.i1': 'ead84f4fb757ca0f',
		's1.b0.i2': '87f21dd47387bac3',
		's1.b0.i3': 'af9ec0cba838f655',
		's1.b0.i4': '1b2a5098052b8ff8',
		's1.b1': '0d3676720732af06',
		's2.heading': 'f19b41939205e435',
		's2.b0.i0': 'b3b37b02fd467db1',
		's2.b0.i1': '7f71eafa5764e403',
		's2.b0.i2': '6767bf794aa65911',
		's2.b0.i3': 'ee4547b1c01ff4ac',
		's2.b0.i4': '063f61535cd2fb1b',
		's2.b1': 'f14c71a464d168d2',
		's3.heading': 'a8db4341666c40cf',
		's3.b0': '26badcfd4e55dca1',
		's3.b1': '7b923dab4d8124c3',
		's3.b2': '037d246d251cccc1',
		's4.heading': '9908f65db822f658',
		's4.b0': '753bb2790000e857',
		's4.b1': 'fc3fed34c71d7381',
		's4.b2': '7f7d781c63c0ddd8',
	},
};
